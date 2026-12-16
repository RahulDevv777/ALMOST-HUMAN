import Foundation

/// Asks the owner a yes/no question (a card on screen, or the voice). Returns their answer.
public protocol Confirmer: Sendable {
    func confirm(_ question: String) async -> Bool
}

/// What the UI hears while a turn runs.
public enum TurnEvent: Sendable, Equatable {
    case text(String)
    case toolStarted(id: String, name: String)
    case toolFinished(id: String, name: String, status: ToolStatus)
    case notice(String)
}

public struct TurnOutcome: Sendable {
    public enum Status: Sendable, Equatable { case completed, stopped(String), failed(String) }
    /// The new messages only, the owner's message first.
    public var messages: [ChatMessage]
    public var finalText: String
    public var status: Status
    /// Whether the owner was asked yes or no during the turn.
    public var asked = false

    public init(messages: [ChatMessage], finalText: String, status: Status) {
        self.messages = messages; self.finalText = finalText; self.status = status
    }
}

public struct LoopLimits: Sendable {
    public var maxSteps = 12
    public var maxToolCalls = 40
    public var maxRepeats = 3
    public var maxResultChars = 12_000
    /// How long a model may stay silent before Almost Human gives up on it and tries the backup.
    /// Once it has started answering it gets three times this in all.
    public var stepTimeout: Duration = .seconds(20)
    /// A model that has said nothing at all after this long is passed over at once, but only when another model is
    /// waiting to take over. The last one left gets the full `stepTimeout`. Healthy models start within about 2 s;
    /// the free cloud ones sometimes sit silent for 20 s when busy (2026-12-15). 4 s since 2026-12-16 (owner's OK): the
    /// main brain sat silent 6 to 9 s five times in a quarter of an hour while the second one starts in about 1 s.
    public var firstWordTimeout: Duration = .seconds(4)
    /// A brain that has said nothing after this long gets company: the next brain is asked as well and whichever
    /// starts first answers; the other is stopped (owner's OK, 2026-12-16). Costs a second request only on slow
    /// moments. Nil goes back to passing a silent brain over after `firstWordTimeout`.
    public var hedgeAfter: Duration? = .milliseconds(1500)
    /// The longest one request may take before Almost Human stops and tells the owner where she got to.
    public var turnBudget: Duration = .seconds(90)
    /// Steps in a row where everything failed before Almost Human stops and says what's in the way.
    public var maxFailStreak = 3
    /// False for a background agent: its question may wait a long while for the owner, and that isn't its work.
    public var answerTimeCounts = true
    /// How hard the brain thinks before each step. Low keeps a thinking model quick (it decides what to click, it
    /// doesn't solve puzzles); nil leaves the provider's default, which is its most effort.
    public var reasoningEffort: String? = "low"
    /// For a short, plain request ("open Notes", "add milk to my list"): no hidden thinking at all. A model that
    /// thinks even at "low" wrote about 115 hidden words before adding a reminder, and gave the same answer in half
    /// the time without them (measured 2026-12-16). Anything longer or harder keeps `reasoningEffort`.
    public var quickEffort: String? = "none"
    public init() {}
}

/// One turn: the model thinks, calls tools, sees results, and answers. Every call is checked against
/// its schema and the safety gate before it runs, and every result goes back to the model.
public struct AgentLoop: Sendable {
    private let router: Router
    private let client: @Sendable (ModelRef) -> ModelClient?
    private let registry: ToolRegistry
    private let gate: @Sendable () -> SafetyGate
    private let confirmer: Confirmer
    private let log: ActivityLog?
    private let limits: LoopLimits

    public init(router: Router, client: @escaping @Sendable (ModelRef) -> ModelClient?, registry: ToolRegistry,
                gate: @escaping @Sendable () -> SafetyGate, confirmer: Confirmer, log: ActivityLog? = nil, limits: LoopLimits = .init()) {
        self.router = router; self.client = client; self.registry = registry; self.gate = gate
        self.confirmer = confirmer; self.log = log; self.limits = limits
    }

    /// How words said while she works are put to the brain.
    /// What a step sends: only the newest screen read is whole. Older reads of the screen (`operate`, `inspect`,
    /// `look`) are out of date, and each one is thousands of words: a long Safari task grew from 12,000 to 65,000
    /// words in 90 s and one step took 26 s (2026-12-16). What was done stays; the old view is cut.
    static let screenTools: Set<String> = ["operate", "inspect", "look"]
    static func oldScreensCut(_ messages: [ChatMessage]) -> [ChatMessage] {
        guard let newest = messages.lastIndex(where: { $0.role == .tool && screenTools.contains($0.toolName ?? "") }) else { return messages }
        return messages.enumerated().map { i, m in
            guard i < newest, m.role == .tool, screenTools.contains(m.toolName ?? "") else { return m }
            var text = m.text
            if let r = text.range(of: "Now showing:") { text = String(text[..<r.lowerBound]) }
            if text.count > 400 { text = String(text.prefix(400)) + " …" }
            var copy = m
            copy.parts = [.text(text + "[an older view of the screen, cut: the newest one is further down]")]
            return copy
        }
    }

    static func steerNote(_ words: [String]) -> String {
        let said = words.map { "«\($0.prefix(300))»" }.joined(separator: " then ")
        return "(While you were working, the owner said: \(said). If it changes or adds to what you are doing, follow it now and carry on from where you are, without starting over or redoing what is done. If it wasn't meant for you, ignore it and carry on with the task; don't mention it and don't reply with \(Overheard.marker).)"
    }

    public func run(system: String, history: [ChatMessage], user: ChatMessage, slot: Slot = .main, turn: Int,
                    sendsAsk: @escaping @Sendable () async -> Bool = { false },
                    beforeStep: @escaping @Sendable () async -> Void = {},
                    steers: @escaping @Sendable () -> [String] = { [] },
                    onEvent: @escaping @Sendable (TurnEvent) -> Void) async -> TurnOutcome {
        var new: [ChatMessage] = [user]
        // What the owner said while she worked, taken in at the start of a step, never between a tool call and its
        // answer (owner's "start", 2026-12-16: steering like Skydive).
        var waitingSteers: [String] = []
        let candidates = await router.candidates(for: slot)
        var i = 0
        var seen: [String: Int] = [:]
        var totalCalls = 0
        var ownerSaidNo = false
        var claimed: String?   // what she said was done, when nothing had been
        var extra: [Int] = []
        let asked = Flag()
        let ownerWords = Self.ownerWords(user.text)
        var held: Set<String>?
        var failStreak = 0
        // Changes that already worked this turn, and the step a backup brain took over: a backup must not redo what
        // the first brain did ("close Safari" ran twice and she reported a failure, 2026-12-15).
        var doneActs: [String: (step: Int, text: String)] = [:]
        var switchedAt = -1
        // A brain passed over for being slow gets one more go, with the full wait, before she gives up (2026-12-16:
        // the main brain was skipped after 4 s, the backup's connection died, and the request ended).
        var wentBack = false
        var stepNo = 0
        let clock = ContinuousClock(), started = clock.now
        let declarations = registry.declarations.map(Self.withReport)
        let effort = Self.quick(ownerWords) ? limits.quickEffort : limits.reasoningEffort
        var waited = Duration.zero   // time spent waiting before steps, which the budget doesn't count
        func overTime() -> Bool { clock.now - started - waited > limits.turnBudget }
        func end(_ status: TurnOutcome.Status, _ text: String) -> TurnOutcome {
            var o = TurnOutcome(messages: new.enumerated().filter { !extra.contains($0.offset) }.map(\.element), finalText: text, status: status); o.asked = asked.isSet; return o
        }
        func stopped(_ why: String) -> TurnOutcome { end(.stopped(why), why) }
        func failed(_ why: String) -> TurnOutcome { end(.failed(why), why) }

        for _ in 0..<limits.maxSteps {
            stepNo += 1
            let waitedFrom = clock.now
            await beforeStep()
            waited += clock.now - waitedFrom
            if Task.isCancelled { return stopped("Stopped.") }
            let steered = waitingSteers + steers()
            waitingSteers = []
            if !steered.isEmpty {
                let note = Self.steerNote(steered)
                // Merged into a user message just before, so two never follow each other.
                if let last = new.last, last.role == .user, case .text(let t)? = last.parts.first {
                    new[new.count - 1] = ChatMessage(role: .user, parts: [.text(t + "\n" + note)] + last.parts.dropFirst())
                } else {
                    new.append(.user(note))
                }
                try? await log?.record(ActivityEvent(at: Date(), turn: turn, kind: .notice, data: .object(["note": .string("steered while working")])))
            }
            // One model step. A model that fails before saying anything hands over to the next one.
            var text = "", calls: [ToolCall] = []
            while true {
                guard i < candidates.count else { return failed("No model is ready. Add a key in Settings, under Brain.") }
                let ref = candidates[i]
                guard let model = client(ref) else { i += 1; continue }
                let request = ModelRequest(model: ref.model, system: system, messages: history + Self.oldScreensCut(new), tools: declarations,
                                           reasoning: effort)
                let limit = limits.stepTimeout
                let hasBackup = candidates.dropFirst(i + 1).contains { client($0) != nil }
                // A brain silent after `hedgeAfter` gets company: the next one is asked too, and whichever starts first
                // answers (owner's OK, 2026-12-16: a silent first brain cost 4 s seven times in ten requests).
                // A brain on another service first: when one service is busy, its other brains usually are too.
                let later = candidates.dropFirst(i + 1).filter { client($0) != nil }
                let hedgeTo: ModelRef? = hasBackup && !wentBack && limits.hedgeAfter != nil
                    ? (later.first { $0.provider != ref.provider } ?? later.first) : nil
                let early: Duration? = hasBackup && !wentBack && hedgeTo == nil ? min(limits.firstWordTimeout, limit) : nil
                var current = ref
                var got = StepSoFar()
                var stepStart = ContinuousClock.now
                var racers: [Racer] = []
                do {
                    let a = Racer(ref: ref, model: model, request: request, onText: { onEvent(.text($0)) })
                    racers = [a]
                    var winner = a
                    if let hedgeTo, let hedge = limits.hedgeAfter, let other = client(hedgeTo) {
                        await withTaskCancellationHandler { await a.waitForStart(upTo: hedge) } onCancel: { a.cancel() }
                        if !a.started && !a.isOver && !Task.isCancelled {
                            let b = Racer(ref: hedgeTo, model: other, request: ModelRequest(model: hedgeTo.model, system: system, messages: history + Self.oldScreensCut(new),
                                                                                         tools: declarations, reasoning: effort),
                                          onText: { onEvent(.text($0)) })
                            racers.append(b)
                            try? await log?.record(ActivityEvent(at: Date(), turn: turn, kind: .notice, data: .object(["note": .string("\(a.ref.provider) slow to start, asked \(b.ref.provider) as well")])))
                            winner = await withTaskCancellationHandler { await Racer.first(a, b, giveUpAfter: limit) } onCancel: { a.cancel(); b.cancel() }
                            let loser = winner === a ? b : a
                            loser.cancel()
                            if winner === a, !a.started, b.isOver, !Task.isCancelled {
                                // The backup failed before the first brain said a word: the first brain's request may be
                                // stuck (2026-12-16, a stale connection), so it is asked afresh at once, with the full wait.
                                a.cancel()
                                wentBack = true
                                let note = "\(b.ref.provider) didn't answer, so back to \(a.ref.provider) for a fresh try."
                                onEvent(.notice(note))
                                try? await log?.record(ActivityEvent(at: Date(), turn: turn, kind: .notice, data: .object(["note": .string(note)])))
                                continue
                            }
                            if winner === b {
                                try? await log?.record(ActivityEvent(at: Date(), turn: turn, kind: .notice, data: .object(["note": .string("brain step"), "model": .string(a.ref.description),
                                    "first_seconds": .number(Self.stepSeconds(ContinuousClock.now - a.began)), "total_seconds": .number(Self.stepSeconds(ContinuousClock.now - a.began)),
                                    "words_in": .number(0), "words_out": .number(0)])))
                                if !a.started { await router.coolDown(a.ref, seconds: 10) }
                                i = candidates.firstIndex(of: b.ref)!
                                switchedAt = stepNo
                                let note = b.started ? "\(a.ref.provider) was slow, so \(b.ref.provider) started first and took this one."
                                    : "Neither \(a.ref.provider) nor \(b.ref.provider) said anything in time."
                                onEvent(.notice(note))
                                try? await log?.record(ActivityEvent(at: Date(), turn: turn, kind: .notice, data: .object(["note": .string(note)])))
                            }
                        }
                    }
                    current = winner.ref
                    got = winner.got
                    stepStart = winner.began
                    winner.goLive()
                    // A model that goes quiet must not keep Almost Human "thinking" forever.
                    let finished = try await withTaskCancellationHandler {
                        try await winner.finish(silence: limit, early: winner === a ? early : nil)
                    } onCancel: { winner.cancel() }
                    (text, calls) = (got.text, got.calls)
                    // How long this model took to start and to finish (no words): to tell a slow provider from a slow Mac.
                    let took = ContinuousClock.now - stepStart, firstIn = got.firstSignal.map { $0 - stepStart }
                    try? await log?.record(ActivityEvent(at: Date(), turn: turn, kind: .notice, data: .object(["note": .string("brain step"), "model": .string(current.description),
                        "first_seconds": .number(Self.stepSeconds(firstIn ?? took)), "total_seconds": .number(Self.stepSeconds(took)),
                        "words_in": .number(Double(got.usage?.input ?? 0)), "words_out": .number(Double(got.usage?.output ?? 0))])))
                    if !finished {
                        NSLog("[almost-human] model %@ timed out", current.description)
                        throw ProviderError.network("No answer in time.")
                    }
                    break
                } catch {
                    for r in racers { r.cancel() }
                    let spoke = got.spoke
                    if error is CancellationError || Task.isCancelled { return stopped("Stopped.") }
                    let ref = current
                    let name = ref.provider
                    let pe = error as? ProviderError
                    var seconds = 10.0
                    if case .rateLimited(let after)? = pe { seconds = after ?? 30 }
                    if pe?.isTransient == true { await router.coolDown(ref, seconds: seconds) }
                    if spoke { return failed("\(name) stopped mid-answer. Ask me again?") }
                    guard let pe, pe.isTransient else { return failed("\(name) couldn't answer: \(error)") }
                    if !wentBack, let next = candidates.dropFirst(i + 1).first(where: { client($0) != nil }) {
                        i = candidates.firstIndex(of: next)!
                        switchedAt = stepNo
                        let note = "\(name) is busy, using \(next.provider) for this one."
                        onEvent(.notice(note))
                        try? await log?.record(ActivityEvent(at: Date(), turn: turn, kind: .notice, data: .object(["note": .string(note)])))
                        continue
                    }
                    if !wentBack, let back = candidates.prefix(i).first(where: { client($0) != nil }), back != ref {
                        wentBack = true
                        i = candidates.firstIndex(of: back)!
                        switchedAt = stepNo
                        let note = "\(name) didn't answer, so back to \(back.provider) for this one."
                        onEvent(.notice(note))
                        try? await log?.record(ActivityEvent(at: Date(), turn: turn, kind: .notice, data: .object(["note": .string(note)])))
                        continue
                    }
                    if case .rateLimited = pe {
                        return failed("\(name)'s free limit is used up for now. Try again in a minute, or add a backup model in Settings.")
                    }
                    return failed("\(name) isn't answering right now. Try again in a moment.")
                }
            }

            new.append(.assistant(text, calls: calls))
            // Every call the model made gets an answer, even when the turn stops here; a call left
            // unanswered makes providers reject every later request in the conversation.
            func stopBeforeRunning(_ why: String) -> TurnOutcome {
                for c in calls { new.append(.toolResult(callID: c.id, name: c.name, result: .failed("Not run: stopped."))) }
                return stopped(why)
            }
            if Task.isCancelled { return stopBeforeRunning("Stopped.") }
            // Saying it is done is not doing it: sent back once (2026-12-15).
            if calls.isEmpty, let said = claimed, text.isEmpty {
                new.removeLast(2)   // the empty reply and the note
                extra = []
                return end(.completed, said)
            }
            if calls.isEmpty, totalCalls == 0, !registry.declarations.isEmpty, Self.claimsDone(text) {
                claimed = text
                // The claim and the note to her are not part of the conversation that is kept.
                extra = [new.count - 1, new.count]
                new.append(.user(Self.doItNow))
                continue
            }
            if calls.isEmpty { return end(.completed, text) }

            // The owner said no: the model may answer in words, but tries nothing else (no asking again).
            if ownerSaidNo {
                for c in calls { new.append(.toolResult(callID: c.id, name: c.name, result: .failed("Not run: the owner said no."))) }
                return stopped(text.isEmpty ? "Okay, I'll leave that." : text)
            }
            for c in calls {
                let key = c.name + "|" + Self.withoutReport(c.arguments).encoded()
                seen[key, default: 0] += 1
                if seen[key]! > limits.maxRepeats { return stopBeforeRunning("I was going round in circles, so I stopped.") }
            }
            totalCalls += calls.count
            if totalCalls > limits.maxToolCalls { return stopBeforeRunning("That took too many steps, so I stopped. Here's where I got to.") }

            let key = { (c: ToolCall) in c.name + "|" + Self.withoutReport(c.arguments).encoded() }
            let redo: [Int: ToolResult] = Dictionary(uniqueKeysWithValues: calls.enumerated().compactMap { n, c in
                guard let d = doneActs[key(c)], d.step < switchedAt else { return nil }
                return (n, ToolResult.ok("Already done earlier in this request, so not done again: \(d.text.prefix(200))"))
            })
            let toRun = calls.enumerated().filter { redo[$0.offset] == nil }.map(\.element)
            let (ran, declined, answering) = await runCalls(toRun, turn: turn, sendsAsk: sendsAsk, asked: asked, held: held, ownerWords: ownerWords, onEvent: onEvent)
            var ranIter = ran.makeIterator()
            let results = calls.indices.map { redo[$0] ?? ranIter.next()! }
            for (c, r) in zip(calls, results) where r.status == .ok && !r.text.hasPrefix("Already done earlier") {
                if case .ready(_, _, let risk) = prepare(c), risk != .observe { doneActs[key(c)] = (stepNo, r.text) }
            }
            if !limits.answerTimeCounts { waited += answering }
            for r in results { if let only = r.only { held = Set(only) } }
            if declined { ownerSaidNo = true }
            // Never loop on without answering (BUGS #23): stop when stuck or when it's taking too long.
            failStreak = results.allSatisfy { $0.status == .failed } ? failStreak + 1 : 0
            if failStreak >= limits.maxFailStreak, !Task.isCancelled {
                for (c, r) in zip(calls, results) { new.append(.toolResult(callID: c.id, name: c.name, result: r)) }
                // A refusal that tells the model what to do next is never read out.
                let why = results.last?.only == nil ? Self.plain(results.last?.text ?? "") : ""
                return stopped("I'm stuck, so I stopped trying." + (why.isEmpty ? "" : " The problem: \(why)") + Self.doneSoFar(new))
            }
            if overTime(), !Task.isCancelled {
                for (c, r) in zip(calls, results) { new.append(.toolResult(callID: c.id, name: c.name, result: r)) }
                return stopped("That was taking too long, so I stopped here." + Self.doneSoFar(new) + " Say \"keep going\" if you want me to carry on.")
            }
            for (c, r) in zip(calls, results) { new.append(.toolResult(callID: c.id, name: c.name, result: r)) }
            if Task.isCancelled { return stopped("Stopped.") }
            // Said while that ran: the brain hears it before she reports.
            waitingSteers += steers()
            // It worked, plainly, and she had already said what she'd report: no second trip to the brain (owner,
            // 2026-12-16: faster without giving anything up). Anything else goes back to the brain as before.
            if !declined, held == nil, waitingSteers.isEmpty, let line = Self.report(calls, results, risk: { c in
                if case .ready(_, _, let risk) = prepare(c) { return risk }
                return nil
            }) {
                new.append(.assistant(line, calls: []))
                onEvent(.text(line))
                try? await log?.record(ActivityEvent(at: Date(), turn: turn, kind: .notice, data: .object(["note": .string("reported without a second trip")])))
                return end(.completed, line)
            }
        }
        return stopped("That took too many steps, so I stopped. Here's where I got to.")
    }

    /// A short, plain request: one thing to do or ask, in a few words, nothing to work out.
    static func quick(_ words: String) -> Bool {
        let t = " " + words.lowercased().replacingOccurrences(of: "\u{2019}", with: "'") + " "
        let count = t.split(whereSeparator: { $0 == " " || $0 == "\n" }).count
        guard count > 0, count <= 12 else { return false }
        if t.contains(",") || t.contains(";") { return false }
        let harder = [" and ", " then ", " after ", " before ", " if ", " why ", " how ", " explain", " draw", " teach", " compare",
                      " plan", " write ", " fix", " help me", " figure", " work out", " should i", " what do you think", " which is better",
                      " summar", " translate", " calculate", " fill ", " form"]
        return !harder.contains { t.contains($0) }
    }

    // MARK: reporting back in one trip

    /// Tools whose plain success can be reported with the line written beside the call. Not `operate`: its result
    /// shows the window afterwards for her to check that the clicks and typing really worked.
    static let reportTools: Set<String> = ["reminders", "calendar", "notes", "notebook", "memory", "open", "send_message",
                                           "mail", "trash", "write_file", "move_files", "schedule", "scheduled_message", "watch", "shortcut"]

    static let reportField = JSONSchema.string("What you'll say to the owner once this has worked: one short, natural spoken line (\"Done, it's on your list for five.\"). Fill it in whenever the result can't change what you'd say; leave it out when you need to see the result first (anything you look up, list or read).")

    /// The declaration with `say` added, for the tools above.
    static func withReport(_ d: ToolDeclaration) -> ToolDeclaration {
        guard reportTools.contains(d.name), case .object(var props, let required, let desc) = d.parameters, props["say"] == nil else { return d }
        props["say"] = reportField
        return ToolDeclaration(name: d.name, description: d.description, parameters: .object(props, required: required, desc))
    }

    static func withoutReport(_ args: JSONValue) -> JSONValue {
        guard case .object(var o) = args, o["say"] != nil else { return args }
        o["say"] = nil
        return .object(o)
    }

    /// The line to say when every call was a change (or an open) from the tools above, each worked plainly, and each
    /// came with its line. Nil sends the results back to the brain as before: something looked up, something
    /// unexpected ("Already there"), unconfirmed, failed or held.
    static func report(_ calls: [ToolCall], _ results: [ToolResult], risk: (ToolCall) -> RiskClass?) -> String? {
        guard !calls.isEmpty, calls.count == results.count else { return nil }
        var line = ""
        for (c, r) in zip(calls, results) {
            guard reportTools.contains(c.name), let say = c.arguments["say"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !say.isEmpty, r.status == .ok, r.only == nil, r.images.isEmpty, plain(result: r.text) else { return nil }
            guard let k = risk(c), !k.isBlocked else { return nil }
            if k == .observe, c.name != "open" { return nil }
            line = say
        }
        return line
    }

    /// A result that only confirms: nothing already there, nothing half done, nothing she couldn't check.
    static func plain(result text: String) -> Bool {
        let t = text.lowercased()
        let different = ["already", "[unverified]", "not added", "not saved", "couldn't", "could not", "can't", "cannot", "but ",
                         "however", "instead", "nothing changed", "no change", "several", "not found", "didn't", "did not", "failed",
                         "ask which", "ask them", "tell them", "warning", "note:"]
        return !different.contains { t.contains($0) }
    }

    /// Words that say something has been done. Deliberately narrow: offers and questions don't count.
    static func claimsDone(_ text: String) -> Bool {
        let t = text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        let verbs = "(added|set|saved|put|popped|noted|scheduled|created|sent|deleted|moved|booked|updated)"
        let claims = [#"\bi('ve| have)? (just |now |already )?"# + verbs + #"\b"#,
                      #"\bi'll (remind|nudge|ping|wake) you\b"#,
                      #"(^|[.!] )(done[,.!]|all set|consider it done|(added|saved|popped|put) (it|that))"#,
                      #"\breminder('s| is| has been) (set|added|saved)"#]
        return claims.contains { t.range(of: $0, options: .regularExpression) != nil }
    }

    /// The owner's own words in a turn's message, without the state block the app puts in front.
    static func ownerWords(_ message: String) -> String {
        guard message.hasPrefix("<state>"), let end = message.range(of: "</state>", options: .backwards) else { return message }
        return String(message[end.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static let deleteVerbs = ["delete", "remove", "erase", "trash", "bin", "get rid of", "clear", "cancel", "forget", "throw away"]

    /// Whether the owner asked, in their own words, to delete the very thing these arguments name. Only the thing
    /// itself counts (a reminder's title, the last part of a path, a routine's name), never the list or folder it is
    /// in, and never "forget everything"; and the name must come after the delete word, not after "in" or "from"
    /// ("delete the old report in Documents" names the report, not Documents). Audit 2026-12-15, finding 1.
    static func named(_ args: JSONValue, in words: String) -> Bool {
        func plain(_ s: String) -> String {
            String(s.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }).split(separator: " ").joined(separator: " ")
        }
        if let action = args["action"]?.stringValue, action.contains("all") { return false }
        let said = " " + plain(words) + " "
        guard let verb = deleteVerbs.compactMap({ said.range(of: " " + $0 + " ") }).min(by: { $0.lowerBound < $1.lowerBound }) else { return false }
        let after = String(said[verb.upperBound...])
        var names: [String] = []
        for key in ["title", "name"] { if let t = args[key]?.stringValue { names.append(t) } }
        if let path = args["path"]?.stringValue {
            let file = (path as NSString).lastPathComponent
            names += [file, (file as NSString).deletingPathExtension]
        }
        let places: Set<String> = ["in", "from", "on", "inside", "under", "within", "at"]
        return names.map(plain).contains { name in
            guard name.count >= 3, let r = (" " + after).range(of: " " + name + " ") else { return false }
            let before = (" " + after)[..<r.lowerBound].split(separator: " ").last.map(String.init) ?? ""
            return !places.contains(before)
        }
    }

    private static let doItNow = "[A note from the app, not from the owner] You just said it was done, but you did nothing: no tool ran. Do it now with your tools, then tell them in one short line. If you truly cannot, say so plainly. If it was already done earlier in this conversation or nothing needed doing, reply with nothing."

    // MARK: running calls

    private enum Prepared {
        case done(ToolResult)
        case ready(ToolSpec, JSONValue, RiskClass)
    }

    private func prepare(_ c: ToolCall) -> Prepared {
        guard let spec = registry.spec(named: c.name) else { return .done(.failed(registry.unknownToolMessage(c.name))) }
        if c.meta["invalidArguments"] == .bool(true) {
            return .done(.failed("Arguments were not valid: they weren't readable JSON. Fix them and call again."))
        }
        switch SchemaCheck.clean(c.arguments, against: spec.declaration.parameters) {
        case .failure(let e): return .done(.failed("Arguments were not valid: \(e.problems.joined(separator: "; ")). Fix them and call again."))
        case .success(let args): return .ready(spec, args, spec.classify(args))
        }
    }

    /// Runs a step's calls. Neighbouring read-only calls run together; anything that changes things runs
    /// alone, in the order the model gave. Results come back in call order.
    private func runCalls(_ calls: [ToolCall], turn: Int, sendsAsk: @escaping @Sendable () async -> Bool, asked: Flag, held: Set<String>?,
                          ownerWords: String = "", onEvent: @escaping @Sendable (TurnEvent) -> Void) async -> ([ToolResult], declined: Bool, answering: Duration) {
        let prepared = calls.map(prepare)
        var results = [ToolResult?](repeating: nil, count: calls.count)
        var declined = false
        var answering = Duration.zero
        var held = held
        func isHeld(_ c: ToolCall) -> Bool { held.map { !$0.contains(c.name) } ?? false }
        let notRun = ToolResult.failed("Not run: the step before it didn't work, so don't do this now. Tell them what didn't work and why.")
        var idx = 0
        while idx < calls.count {
            // A run of observe calls goes out together.
            var batch: [Int] = []
            while idx < calls.count, case .ready(_, _, .observe) = prepared[idx] { batch.append(idx); idx += 1 }
            if !batch.isEmpty {
                // Time the owner spends typing in her box is their time, like answering a question.
                let typing = batch.contains { calls[$0].name == "type_box" }
                let clock = ContinuousClock(), began = clock.now
                defer { if typing { answering += clock.now - began } }
                await withTaskGroup(of: (Int, ToolResult).self) { g in
                    for b in batch {
                        guard case .ready(let spec, let args, _) = prepared[b] else { continue }
                        let call = calls[b]
                        if isHeld(call) { results[b] = notRun; continue }
                        g.addTask { (b, await self.execute(spec, args, call, turn: turn, onEvent: onEvent)) }
                    }
                    for await (b, r) in g { results[b] = r }
                }
                for b in batch where isHeld(calls[b]) { await logNotRun(calls[b], notRun, turn: turn) }
                continue
            }
            let call = calls[idx]
            if Task.isCancelled {
                results[idx] = .failed("Not run: stopped.")
                idx += 1
                continue
            }
            if isHeld(call) {
                results[idx] = notRun
                await logNotRun(call, notRun, turn: turn)
                idx += 1
                continue
            }
            switch prepared[idx] {
            case .done(let r):
                await logNotRun(call, r, turn: turn)
                onEvent(.toolStarted(id: call.id, name: call.name))
                onEvent(.toolFinished(id: call.id, name: call.name, status: r.status))
                results[idx] = r
            case .ready(let spec, let args, let risk):
                if declined {
                    results[idx] = .failed("Skipped: an earlier step was declined.")
                    break
                }
                var verdict = gate().verdict(for: risk)
                // Owner, 2026-12-15: "delete the dentist reminder" is already the yes, when what is deleted is what they named.
                if case .ask = verdict, case .outward(.delete, _) = risk, Self.named(args, in: ownerWords) {
                    try? await log?.record(ActivityEvent(at: Date(), turn: turn, kind: .notice, data: .object(["note": .string("delete named by the owner, not asked")])))
                    verdict = .allow
                }
                // During a shortcut a send asks first, whatever is switched off in Settings.
                if case .allow = verdict, let question = spec.sends(args), await sendsAsk() { verdict = .ask(question) }
                // Never ask for a yes that would then be refused (BUG-34).
                if case .ask = verdict, let early = await spec.precheck(args, ToolContext(turn: turn, callID: call.id)) {
                    results[idx] = early
                    await logNotRun(call, early, turn: turn)
                    break
                }
                switch verdict {
                case .allow:
                    results[idx] = await execute(spec, args, call, turn: turn, onEvent: onEvent)
                case .block(let reason):
                    results[idx] = .failed("Blocked: \(reason)")
                    await logNotRun(call, .failed("Blocked: \(reason)"), turn: turn)
                case .ask(let question):
                    asked.set()
                    var logged = question
                    if case .outward(.scheduledSend, _) = risk { logged = "set up a scheduled message" }   // never its text or person
                    if case .outward(.connection, _) = risk { logged = "asked to use \(call.name)" }   // never what would be sent
                    try? await log?.record(ActivityEvent(at: Date(), turn: turn, kind: .notice, data: .object(["asked": .string(logged)])))
                    let clock = ContinuousClock(), askedAt = clock.now
                    let yes = await confirmer.confirm(question)
                    answering += clock.now - askedAt
                    try? await log?.record(ActivityEvent(at: Date(), turn: turn, kind: .notice, data: .object(["answer": .string(yes ? "yes" : "no")])))
                    if Task.isCancelled {
                        results[idx] = .failed("Not run: stopped.")
                    } else if yes {
                        results[idx] = await execute(spec, args, call, turn: turn, onEvent: onEvent)
                    } else {
                        declined = true
                        results[idx] = .failed("The owner said no, so this was not done. Don't try another way; just say you left it.")
                    }
                }
            }
            if let only = results[idx]?.only { held = Set(only) }
            idx += 1
        }
        return (results.map { $0 ?? .failed("Not run.") }, declined, answering)
    }

    /// A call that was refused before running still leaves a line in the log (BUG-17): the tool and why, no arguments.
    private func logNotRun(_ call: ToolCall, _ r: ToolResult, turn: Int) async {
        var data: [String: JSONValue] = ["tool": .string(call.name), "status": .string(r.status.rawValue)]
        if !Connections.isConnection(call.name) { data["why"] = .string(String(r.text.prefix(200))) }
        try? await log?.record(ActivityEvent(at: Date(), turn: turn, kind: .toolEnd, data: .object(data)))
    }

    private func execute(_ spec: ToolSpec, _ args: JSONValue, _ call: ToolCall, turn: Int,
                         onEvent: @escaping @Sendable (TurnEvent) -> Void) async -> ToolResult {
        onEvent(.toolStarted(id: call.id, name: call.name))
        // A connected service: its name, the action and how it went. Never what was sent or came back.
        let hidden = Connections.isConnection(call.name)
        let started: [String: JSONValue] = hidden ? ["tool": .string(call.name)] : ["tool": .string(call.name), "args": args]
        try? await log?.record(ActivityEvent(at: Date(), turn: turn, kind: .toolStart, data: .object(started)))
        let ctx = ToolContext(turn: turn, callID: call.id)
        var result = await Self.withTimeout(spec.timeout) { try await spec.run(args, ctx) }
            ?? .failed("Timed out after \(Self.seconds(spec.timeout)) seconds.")
        if result.text.count > limits.maxResultChars {
            let extra = result.text.count - limits.maxResultChars
            result.text = String(result.text.prefix(limits.maxResultChars)) + "\n[cut: \(extra) more characters]"
        }
        onEvent(.toolFinished(id: call.id, name: call.name, status: result.status))
        var end: [String: JSONValue] = ["tool": .string(call.name), "status": .string(result.status.rawValue)]
        // Why it failed (our own message, short), so problems are diagnosed from the log, not guessed.
        if result.status != .ok, !hidden { end["why"] = .string(String(result.text.prefix(200))) }
        try? await log?.record(ActivityEvent(at: Date(), turn: turn, kind: .toolEnd, data: .object(end)))
        return result
    }

    /// Runs `op`, giving up after `limit` even if the tool ignores cancellation. nil means it timed out.
    /// Cancelling the caller (the owner said stop) ends it at once with "Stopped.".
    static func withTimeout(_ limit: Duration, _ op: @escaping @Sendable () async throws -> ToolResult) async -> ToolResult? {
        if Task.isCancelled { return .failed("Stopped.") }
        let race = Race()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<ToolResult?, Never>) in
                race.attach(cont)
                race.add(Task {
                    let r: ToolResult
                    do { r = try await op() } catch { r = .failed(Self.describe(error)) }
                    race.finish(r)
                })
                race.add(Task {
                    try? await Task.sleep(for: limit)
                    if !Task.isCancelled { race.finish(nil) }
                })
            }
        } onCancel: {
            race.finish(.failed("Stopped."))
        }
    }

    static func describe(_ error: Error) -> String {
        if let e = error as? LocalizedError, let d = e.errorDescription { return d }
        return "\(error)"
    }

    static func seconds(_ d: Duration) -> String {
        let s = Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
        if s == s.rounded() { return String(Int(s)) }
        var t = String(format: "%.2f", s)
        while t.hasSuffix("0") { t.removeLast() }
        return t
    }
}

final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false
    var isSet: Bool { lock.withLock { on } }
    func set() { lock.withLock { on = true } }
}

/// The first of the tool, the timer and a cancel to finish wins; the others are cancelled.
/// Safe whichever order attach, add and finish happen in.
private final class Race: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<ToolResult?, Never>?
    private var tasks: [Task<Void, Never>] = []
    private var finished = false
    private var result: ToolResult?

    func attach(_ c: CheckedContinuation<ToolResult?, Never>) {
        let early: Bool = lock.withLock { if finished { return true }; continuation = c; return false }
        if early { c.resume(returning: lock.withLock { result }) }
    }

    func add(_ t: Task<Void, Never>) {
        let cancel: Bool = lock.withLock { if finished { return true }; tasks.append(t); return false }
        if cancel { t.cancel() }
    }

    func finish(_ r: ToolResult?) {
        let (c, ts): (CheckedContinuation<ToolResult?, Never>?, [Task<Void, Never>]) = lock.withLock {
            if finished { return (nil, []) }
            finished = true; result = r
            let c = continuation; continuation = nil
            return (c, tasks)
        }
        ts.forEach { $0.cancel() }
        c?.resume(returning: r)
    }
}

/// What a model has said so far in one step; shared with the timer that watches it.
final class StepSoFar: @unchecked Sendable {
    private let lock = NSLock()
    private var t = "", c: [ToolCall] = [], s = false
    private var last = ContinuousClock.now
    private var first: ContinuousClock.Instant?
    var firstSignal: ContinuousClock.Instant? { lock.withLock { first } }
    var text: String { lock.withLock { t } }
    var calls: [ToolCall] { lock.withLock { c } }
    var spoke: Bool { lock.withLock { s } }
    var lastActivity: ContinuousClock.Instant { lock.withLock { last } }
    private var u: (input: Int, output: Int)?
    /// Tokens in and out, as the provider counted them (0 when it doesn't say).
    var usage: (input: Int, output: Int)? { get { lock.withLock { u } } set { lock.withLock { u = newValue } } }
    func touch() { lock.withLock { last = .now; first = first ?? .now } }
    func add(text: String) { lock.withLock { t += text; s = true; last = .now; first = first ?? .now } }
    func add(call: ToolCall) { lock.withLock { c.append(call); s = true; last = .now; first = first ?? .now } }
}

extension AgentLoop {
    static func stepSeconds(_ d: Duration) -> Double { ((Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18) * 10).rounded() / 10 }

    /// A tool's failure text as words for the owner: the instructions meant for the model are dropped.
    static func plain(_ text: String) -> String {
        let modelOnly = ["don't try", "call again", "fix them", "arguments were not valid", "just say", "use operate", "list them first"]
        let sentences = text.split(whereSeparator: { ".!?\n".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }
        let kept = sentences.filter { s in !s.isEmpty && !modelOnly.contains { s.lowercased().contains($0) } }
        return kept.prefix(2).map { $0 + "." }.joined(separator: " ")
    }

    /// "Done so far: open, send message." from the tools that worked this turn, so nothing is repeated twice.
    static func doneSoFar(_ messages: [ChatMessage]) -> String {
        var names: [String] = []
        for m in messages where m.role == .tool && !m.isError {
            let n = (m.toolName ?? "").replacingOccurrences(of: "_", with: " ")
            if !n.isEmpty, !names.contains(n) { names.append(n) }
        }
        return names.isEmpty ? "" : " Done so far: \(names.joined(separator: ", "))."
    }
}

/// One brain's answer to one step, read in the background. Its words reach the owner only once it is the one chosen,
/// so two brains asked at once never both speak.
final class Racer: @unchecked Sendable {
    let ref: ModelRef
    let got = StepSoFar()
    let began = ContinuousClock.now
    private let lock = NSLock()
    private var live = false, held: [String] = [], over = false
    private let onText: @Sendable (String) -> Void
    private var task: Task<Void, Error>!

    init(ref: ModelRef, model: ModelClient, request: ModelRequest, onText: @escaping @Sendable (String) -> Void) {
        self.ref = ref
        self.onText = onText
        task = Task { [got] in
            defer { self.lock.withLock { self.over = true } }
            for try await e in model.stream(request) {
                switch e {
                case .text(let t):
                    got.add(text: t)
                    // Under the lock, so a word sent live never overtakes words held back before it.
                    self.lock.withLock { if self.live { onText(t) } else { self.held.append(t) } }
                case .toolCall(let c): got.add(call: c)
                case .usage(let i, let o): got.usage = (i, o)
                case .finished(let reason): NSLog("[almost-human] model %@ finished: %@", ref.description, reason)
                case .working: got.touch()
                }
            }
        }
    }

    var started: Bool { got.firstSignal != nil }
    var isOver: Bool { lock.withLock { over } }
    func cancel() { task.cancel() }

    /// Its words go to the owner from now on, starting with any it already wrote.
    func goLive() {
        lock.withLock {
            for t in held { onText(t) }
            held = []
            live = true
        }
    }

    func waitForStart(upTo: Duration) async {
        let until = ContinuousClock.now + upTo
        while !started && !isOver && ContinuousClock.now < until && !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// The one to go on with: the first to start answering. One that fails leaves the other; when neither starts within
    /// `giveUpAfter`, the second, whose silence then ends the step as before.
    static func first(_ a: Racer, _ b: Racer, giveUpAfter: Duration) async -> Racer {
        while !Task.isCancelled {
            if a.started { return a }
            if b.started { return b }
            if a.isOver && b.isOver { return b }
            if a.isOver { return b }
            if b.isOver { return a }
            if ContinuousClock.now - b.began > giveUpAfter { return b }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return a
    }

    /// True when it finished; false when it went silent for `silence` (or said nothing for `early`).
    func finish(silence: Duration, early: Duration?) async throws -> Bool {
        let r = try await withThrowingTaskGroup(of: Bool.self) { g in
            g.addTask { try await self.task.value; return true }
            g.addTask {
                // Times out on silence since the last thing the model sent (review I6), with an overall cap so a model
                // that dribbles forever still ends.
                while true {
                    try await Task.sleep(for: min(silence / 4, .milliseconds(500)))
                    if let early, self.got.firstSignal == nil, ContinuousClock.now - self.began > early { return false }
                    if ContinuousClock.now - self.got.lastActivity > silence { return false }
                    if ContinuousClock.now - self.began > max(silence * 6, .seconds(120)) { return false }
                }
            }
            let r = try await g.next() ?? false
            // Stop the stream itself first: waiting on its value isn't ended by cancelling the group.
            if !r { self.cancel() }
            g.cancelAll()
            return r
        }
        return r
    }
}
