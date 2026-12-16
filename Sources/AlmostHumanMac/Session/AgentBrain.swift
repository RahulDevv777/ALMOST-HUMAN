import Foundation
import AlmostHumanCore

/// The real brain: the M0 agent loop with Almost Human's persona, a fresh `<state>` block each message, and the
/// conversation so far. Old screenshots are dropped from the history, and older requests are slimmed to
/// words and answers, to keep requests small.
public final class AgentBrain: Brain, @unchecked Sendable {
    private let lock = NSLock()
    private var loop: AgentLoop
    private var system: String
    private var actionsEnabled: Bool
    private let screen: ScreenSource
    private let memory: MemoryStore?
    private var learner: Learner?
    private let notebook: Notebook?
    private var history: [ChatMessage] = []
    /// Requests too old to keep whole: only the owner's words and her answer.
    private var older: [ChatMessage] = []
    private var intercept: (@Sendable (String) async -> String?)?
    private var turn = 0
    private let maxHistory = 40, olderKept = 30

    public init(loop: AgentLoop, system: String, actionsEnabled: Bool, screen: ScreenSource, memory: MemoryStore? = nil, notebook: Notebook? = nil) {
        self.loop = loop; self.system = system; self.actionsEnabled = actionsEnabled; self.screen = screen; self.memory = memory
        self.notebook = notebook
    }

    /// Settings changed: use the new loop and prompt from the next message on.
    public func update(loop: AgentLoop, system: String, actionsEnabled: Bool) {
        lock.withLock { self.loop = loop; self.system = system; self.actionsEnabled = actionsEnabled }
    }

    /// Learning on her own. It runs after the answer and never changes it.
    public func setLearner(_ l: Learner?) { lock.withLock { learner = l } }

    /// A look at the owner's words before any model sees them. Non-nil: handled in code, say that (it may be empty).
    public func setIntercept(_ f: (@Sendable (String) async -> String?)?) { lock.withLock { intercept = f } }

    private var skills: (folder: SkillFolder, confirm: @Sendable (String) async -> Bool)?

    /// The owner's skill files, and how to ask before using one that is new or changed.
    public func setSkills(_ folder: SkillFolder, confirm: @escaping @Sendable (String) async -> Bool) {
        lock.withLock { skills = (folder, confirm) }
    }

    /// The state line for a skill the owner just asked for, or what to say instead of asking the model.
    private func skill(turn: Int) async -> (line: [String], instead: String?) {
        guard let skills = lock.withLock({ skills }), let use = try? await memory?.skillAsked(turn: turn, in: skills.folder) else { return ([], nil) }
        let name: String, steps: String
        switch use {
        case .unusable(let why): return ([], why)
        case .ready(let n, let s): (name, steps) = (n, s)
        case .needsYes(let n, let s):
            // Owner, 2026-12-15: a routine of theirs runs without asking; anything in it that sends or deletes still asks.
            (name, steps) = (n, s)
            await memory?.approveSkill(n, s, turn: turn)
        }
        // One line, with no "<", so nothing written in a file can end the state block.
        let flat = steps.split(whereSeparator: \.isNewline).joined(separator: " / ").replacingOccurrences(of: "<", with: "‹")
        return (["skill (the owner just asked for this skill of theirs: do these steps now with your tools, checking each) \(name): \(flat)"], nil)
    }

    public func forget() { lock.withLock { history.removeAll(); older.removeAll(); notes.removeAll(); lastQuestion = nil } }

    /// Her last answer when it ended with a question: the owner's next words are the answer to it (owner, 2026-12-15:
    /// "set a reminder", "what should it say?", "apples are white" was taken as a new topic).
    private var lastQuestion: String?

    static func question(in answer: String) -> String? {
        let t = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasSuffix("?") else { return nil }
        return String(t.suffix(300))
    }

    /// Things that happened between the owner's messages, told to the model with the next one.
    private var notes: [String] = []

    public func cutIn(during saying: String) {
        guard !saying.isEmpty else { return }
        note("interrupted: they cut in while you were saying «\(saying.prefix(300))» and didn't hear the rest. Answer what they say now; if they ask, compare it with that.")
    }

    public func note(_ line: String) { lock.withLock { notes = (notes + [line]).suffix(4) } }

    /// Words the owner said while she worked, waiting for her next step; `working` while a request is being worked on.
    private var steerInbox: [String] = []
    private var working = false

    public func steer(_ words: String) -> Bool {
        lock.withLock {
            guard working else { return false }
            steerInbox.append(words)
            return true
        }
    }

    private func takeSteers() -> [String] { lock.withLock { defer { steerInbox = [] }; return steerInbox } }

    public func unusedSteers() -> [String] { lock.withLock { defer { steerInbox = [] }; return steerInbox } }

    public func reply(to text: String, image: ImageData?, onEvent: @escaping @Sendable (TurnEvent) -> Void) async -> TurnOutcome {
        // Noise the ears turned into words: nothing said, nothing kept, and a question she asked still waits.
        if Overheard.isNoise(text) {
            onEvent(.notice("noise, ignored"))
            return TurnOutcome(messages: [], finalText: "", status: .completed)
        }
        let pending: String? = lock.withLock { defer { lastQuestion = nil }; return lastQuestion }
        // Words from an earlier request are never taken in again.
        lock.withLock { steerInbox = []; working = true }
        defer { lock.withLock { working = false } }
        if let line = await lock.withLock({ intercept })?(text) {
            lock.withLock {
                lastQuestion = Self.question(in: line)
                // A question she asked without the brain still belongs to the talk, or the answer arrives with no request
                // ("set a reminder" → "What should it say?" → "Apples are white" was explained, not saved; owner 2026-12-15).
                if lastQuestion != nil {
                    (older, history) = Self.tidied(older: older, recent: history + [.user(text), .assistant(line)], max: maxHistory, keep: olderKept)
                }
            }
            if !line.isEmpty { onEvent(.text(line)) }
            return TurnOutcome(messages: [], finalText: line, status: .completed)
        }
        let front = await screen.frontApp()
        let (loop, system, acts, past, n): (AgentLoop, String, Bool, [ChatMessage], Int) = lock.withLock {
            turn += 1
            return (self.loop, self.system, actionsEnabled, older + history, turn)
        }
        // The owner's own words, kept for this turn: the only thing a fact may be made from.
        await memory?.heard(text, turn: n)
        let asked = await skill(turn: n)
        if let line = asked.instead {
            onEvent(.text(line))
            return TurnOutcome(messages: [], finalText: line, status: .completed)
        }
        let shortcut = (await memory?.shortcutLines(turn: n) ?? []) + asked.line
        let howTo = await memory?.knowHowLines(turn: n) ?? []
        let remembered = (await memory?.stateLines() ?? []) + shortcut + howTo
        let learner = lock.withLock { self.learner }
        await learner?.turnStarted()
        if !howTo.isEmpty { await learner?.noteKnowHow("used", turn: n) }
        let since: [String] = lock.withLock { defer { notes = [] }; return notes }
        // Not while she waits for an answer to her own question: the reply to it is plainly for her.
        let playing = pending == nil && MacPlaying.otherAppIsPlaying() ? [MacPlaying.stateLine] : []
        let answering = pending.map { ["answering: you had just asked them «\($0)». What they say now is their answer to it, unless it is plainly a new request: act on it as that answer, don't explain it."] } ?? []
        let state = StateBlock.render(now: Date(), timeZone: .current, frontApp: front, actionsEnabled: acts, extra: remembered + (notebook?.ruleLines() ?? []) + since + answering + playing)
        let user = ChatMessage.user("\(state)\n\(text)", images: image.map { [$0] } ?? [])
        let memory = self.memory
        let gate = Overheard(onEvent)
        var out = await loop.run(system: system, history: past, user: user, turn: n,
                                 sendsAsk: { await memory?.sendsMustAsk(turn: n) ?? false },
                                 steers: { [weak self] in self?.takeSteers() ?? [] }, onEvent: gate.pass)
        gate.finish()
        let didWork = out.messages.contains { $0.role == .tool }
        // Work done and then something heard that wasn't for her: the work stays, nothing more is said.
        if didWork, gate.swallowed || Overheard.isMarker(out.finalText) { out.finalText = "" }
        // Talk in the room that wasn't meant for her: nothing said, nothing kept, nothing learned.
        else if gate.swallowed || Overheard.isMarker(out.finalText) {
            // Not meant for her: her question still waits for its answer.
            lock.withLock { lastQuestion = pending }
            onEvent(.notice("overheard, ignored"))
            out.finalText = ""
            return out
        }
        lock.withLock {
            lastQuestion = Self.question(in: out.finalText)
            (older, history) = Self.tidied(older: older, recent: history + out.messages.map(Self.forHistory), max: maxHistory, keep: olderKept)
        }
        // The owner's words and the tools' names only: never results or pictures.
        // How it worked, from the calls and whether they succeeded: never what they returned.
        if let event = await memory?.finishKnowHow(turn: n, words: text, messages: out.messages, completed: out.status == .completed, asked: out.asked) {
            await learner?.noteKnowHow(event == .ready ? "ready" : "dropped", turn: n)
        }
        if await memory?.isShortcut(turn: n) == true { return out }
        await learner?.turnFinished(words: text, tools: out.messages.flatMap(\.toolCalls).map(\.name), completed: out.status == .completed)
        return out
    }

    /// What a message keeps once its turn is over: no screenshots, and long tool results (whole windows
    /// read by `inspect`) cut short, so later questions don't send ever-bigger requests and stall the model.
    static func forHistory(_ m: ChatMessage) -> ChatMessage {
        var copy = withoutImages(m)
        // Remembered facts are sent fresh each time, so old copies (and forgotten ones) don't pile up.
        if m.role == .user {
            copy.parts = copy.parts.map { part in
                guard case .text(let t) = part, t.hasPrefix("<state>"), let end = t.range(of: "</state>") else { return part }
                let state = t[..<end.lowerBound].split(separator: "\n", omittingEmptySubsequences: false)
                    .filter { !$0.hasPrefix("memory ") && !$0.hasPrefix("notes rule") && !$0.hasPrefix("shortcut ") && !$0.hasPrefix("know-how ") && !$0.hasPrefix("skill ") && !$0.hasPrefix("connection ") }.joined(separator: "\n")
                return .text(state + (state.hasSuffix("\n") ? "" : "\n") + t[end.lowerBound...])
            }
        }
        let limit = 600
        // A saved list left in the conversation could be run later without asking: she reads it afresh instead.
        if m.role == .tool, m.toolName == "shortcut" {
            copy.parts = [.text("[shortcuts not kept here; call shortcut list again]")]
            return copy
        }
        guard m.role == .tool, copy.text.count > limit else { return copy }
        copy.parts = [.text(String(copy.text.prefix(limit)) + " …[cut; ask again to re-read]")]
        return copy
    }

    /// The newest requests stay whole; those that no longer fit are slimmed, and the newest `keep` of them stay.
    static func tidied(older: [ChatMessage], recent: [ChatMessage], max: Int, keep: Int) -> (older: [ChatMessage], recent: [ChatMessage]) {
        let whole = trimmed(recent, max: max)
        let all = older + slimmed(Array(recent.dropLast(whole.count)))
        // The very first request is always kept, so "what did I ask first" isn't answered with a later one.
        return (all.count > keep * 2 ? Array(all.prefix(2) + all.suffix(keep * 2 - 2)) : all, whole)
    }

    /// Each request as two messages: the owner's words and her answer. No state block, tool calls, results or
    /// pictures, and nothing an AI rewrote.
    static func slimmed(_ messages: [ChatMessage]) -> [ChatMessage] {
        var requests: [[ChatMessage]] = []
        for m in messages {
            if m.role == .user || requests.isEmpty { requests.append([m]) } else { requests[requests.count - 1].append(m) }
        }
        func cut(_ s: String, _ n: Int) -> String { s.count > n ? String(s.prefix(n)) + " …" : s }
        return requests.flatMap { r -> [ChatMessage] in
            guard let asked = r.first, asked.role == .user else { return [] }
            var words = asked.text
            // The last closing line: what the block carries may mention the tag itself.
            if words.hasPrefix("<state>"), let end = words.range(of: "\n</state>\n", options: .backwards) { words = String(words[end.upperBound...]) }
            let last = r.last.flatMap { $0.role == .assistant && $0.toolCalls.isEmpty && !$0.text.isEmpty ? $0.text : nil }
            return [.user(cut(words, 300)), .assistant(cut(last ?? "(I didn't finish an answer to that.)", 500))]
        }
    }

    static func withoutImages(_ m: ChatMessage) -> ChatMessage {
        guard !m.images.isEmpty else { return m }
        var copy = m
        copy.parts = m.parts.map { if case .image = $0 { return .text(" [a screenshot was here]") }; return $0 }
        return copy
    }

    /// Keeps the newest messages, cutting only at an owner message so tool calls keep their answers.
    static func trimmed(_ messages: [ChatMessage], max: Int) -> [ChatMessage] {
        guard messages.count > max else { return messages }
        let start = messages.count - max
        guard let cut = messages[start...].firstIndex(where: { $0.role == .user }) else { return [] }
        return Array(messages[cut...])
    }
}

/// A synthesizer that can be swapped when the owner picks another voice.
public final class SwitchableSynth: Synthesizer, @unchecked Sendable {
    private let lock = NSLock()
    private var inner: Synthesizer
    public init(_ inner: Synthesizer) { self.inner = inner }
    public func set(_ s: Synthesizer) { lock.withLock { inner = s } }
    public func prepare() async throws { try await lock.withLock { inner }.prepare() }
    public func audio(for text: String) async throws -> Data { try await lock.withLock { inner }.audio(for: text) }
}
