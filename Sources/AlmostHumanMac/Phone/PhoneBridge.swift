import Foundation
import AlmostHumanCore

/// Almost Human on the phone. It runs the conversation turn by turn: the caller speaks, the engine hands over
/// a clip, Almost Human's own ears turn it into words, her brain answers, her own voice is played into the call.
/// Nothing here uses the Mac's speaker or microphone, and nothing existing is changed by it.
/// Only the owner's own line is ever called or answered.
public actor PhoneBridge {
    public enum Status: Sendable, Equatable { case off, starting, ready, inCall, trouble(String) }

    public struct Limits: Sendable {
        public var maxCallSeconds = 600.0
        /// Only a guard against a runaway: how often a watch calls is the owner's to say (down to every minute).
        public var maxOutgoingPerHour = 60
        /// Silent turns in a row before she says goodbye and hangs up.
        public var quietTurns = 2
        /// Seconds the line is given to settle after the owner picks up, so her first words aren't lost.
        public var settle = 1.0
        public init() {}
    }

    private let line: PhoneLine
    private let box = PhoneMailbox()
    private let settings: @Sendable () -> PhoneSettings
    private let brain: Brain
    private let transcribe: @Sendable ([Float]) async throws -> String
    private let synth: Synthesizer
    private let audio: PhoneAudio
    /// True while a Mac conversation turn is running: no call is placed or answered then.
    private let busy: @Sendable () -> Bool
    private let onStatus: @Sendable (Status) -> Void
    /// Called with true when a call begins and false when it ends.
    private let onCall: @Sendable (Bool) -> Void
    /// Called before each answer is thought out, so the brain can be told this is a phone call.
    private let beforeTurn: @Sendable () -> Void
    /// What happened, for the log: steps and reasons only, never words.
    private let onNote: @Sendable (String) -> Void
    private let limits: Limits
    private let now: @Sendable () -> Date

    /// True only inside the phone's own turn, so a question from a Mac conversation is never put to the phone.
    @TaskLocal static var onPhoneTurn = false

    private var registered = false
    private var inCall = false
    private var stopped = false
    /// A call waiting to be placed. `ask`: "keep going?" put after the reading; `done` hears how it went, once.
    private struct Pending {
        let opening: String, reading: [String], at: Date, patience: TimeInterval
        let ask: String?, defaultAnswer: WatchAnswer, every: TimeInterval, done: Report
    }
    private var pending: [Pending] = []
    private var dialed: [Date] = []
    private var serving: Task<Void, Never>?
    private let flag = CallFlag()

    public init(line: PhoneLine, settings: @escaping @Sendable () -> PhoneSettings, brain: Brain,
                transcribe: @escaping @Sendable ([Float]) async throws -> String, synth: Synthesizer,
                audio: PhoneAudio = .live, busy: @escaping @Sendable () -> Bool = { false },
                limits: Limits = Limits(), now: @escaping @Sendable () -> Date = { Date() },
                onStatus: @escaping @Sendable (Status) -> Void = { _ in }, onCall: @escaping @Sendable (Bool) -> Void = { _ in }, beforeTurn: @escaping @Sendable () -> Void = {}, onNote: @escaping @Sendable (String) -> Void = { _ in }) {
        self.line = line; self.settings = settings; self.brain = brain; self.transcribe = transcribe; self.synth = synth
        self.audio = audio; self.busy = busy; self.limits = limits; self.now = now; self.onStatus = onStatus; self.onCall = onCall; self.beforeTurn = beforeTurn; self.onNote = onNote
    }

    /// True during a call. Readable from anywhere without waiting.
    public nonisolated var onThePhone: Bool { flag.value }
    public var isReady: Bool { registered }

    // MARK: Running

    public func start() {
        let s = settings()
        guard s.isReady, serving == nil else { return }
        onStatus(.starting)
        let (line, box) = (self.line, self.box)
        Task { for await e in line.events { box.push(e) }; box.close() }
        line.send(.start(user: s.lineName, domain: s.domain))
        serving = Task { await serve() }
    }

    public func stop() {
        stopped = true
        line.send(.hangup)
        line.stop()
        box.close()
    }

    /// Asks for a call to the owner that opens with `opening`. False when it can't be placed now.
    /// `reading`: what she reads out after the opening (a mail, in short pieces); talking over her stops it.
    /// `ask`: a "keep going?" question asked after the reading and read in code; `done` gets `.missed` when the owner
    /// didn't pick up (or the call was never placed once queued), else `.pickedUp` with their answer.
    public func callOwner(opening: String, reading: [String] = [], ask: String? = nil, defaultAnswer: WatchAnswer = .keep,
                          every: TimeInterval = 300, done: (@Sendable (CallOutcome) -> Void)? = nil) -> Bool {
        guard settings().isReady, registered, !stopped, canDial() else {
            onNote("phone: call not placed (\(!settings().isReady ? "phone not set up" : !registered ? "line not ready" : stopped ? "stopped" : "hourly limit"))")
            return false
        }
        // Asked for during a call, it rings once that call is over.
        pending.append(Pending(opening: opening, reading: reading, at: now(), patience: inCall ? 900 : 120,
                               ask: ask, defaultAnswer: defaultAnswer, every: every, done: Report(done)))
        onNote(inCall ? "phone: call queued until this one ends" : "phone: call queued")
        box.push(.ready)   // wake the loop
        return true
    }

    private func canDial() -> Bool {
        dialed.filter { now().timeIntervalSince($0) < 3600 }.count < limits.maxOutgoingPerHour
    }

    private func serve() async {
        while !stopped {
            for p in pending where now().timeIntervalSince(p.at) > p.patience { p.done.send(.notPlaced) }
            pending.removeAll { now().timeIntervalSince($0.at) > $0.patience }
            if registered, !inCall, !busy(), let p = pending.first {
                pending.removeFirst()
                await outgoing(p)
                continue
            }
            guard let e = await box.next(timeout: 1) else {
                if box.isClosed { break }
                continue
            }
            switch e {
            case .registered: registered = true; onStatus(.ready)
            case .incoming(let from): await incoming(from)
            case .error(let m): onNote("phone: line error"); if !inCall { onStatus(.trouble(m)) }
            default: break
            }
        }
        onStatus(.off)
    }

    // MARK: Calls

    private func outgoing(_ p: Pending) async {
        let opening = p.opening
        defer { p.done.send(.notPlaced) }   // only if nothing was sent before
        guard settings().isReady, canDial() else { return }
        // Her voice is made ready before the phone rings: just after she starts it can take seconds to load,
        // and the owner would pick up to silence and hang up.
        guard (try? await synth.audio(for: opening)) != nil else { onNote("phone: call not placed (the voice isn't ready)"); return }
        dialed.append(now())
        begin()
        defer { end() }
        box.clear()
        onNote("phone: ringing you")
        line.send(.call(to: settings().ownerLine))
        guard await connected(within: 45) else {
            onNote("phone: you didn't pick up, or it was refused")
            p.done.send(.missed)
            line.send(.hangup); _ = await wait(5) { _ in false }; return
        }
        onNote("phone: you picked up")
        await converse(opening: opening, reading: p.reading, ask: p.ask.map { ($0, p.defaultAnswer, p.every, p.done) } ?? nil, picked: p.done)
        onNote("phone: call over")
        line.send(.hangup)   // whatever way the talk ended, the line is let go
    }

    private func incoming(_ from: String) async {
        guard settings().isReady, settings().isOwner(from), !inCall, !busy() else { onNote("phone: a call came in and was turned away"); line.send(.hangup); return }
        begin()
        defer { end() }
        onNote("phone: you called")
        line.send(.answer)
        guard await connected(within: 15) else { onNote("phone: your call didn't connect"); line.send(.hangup); return }
        await converse(opening: "Hi, it's \(Called.current). What can I do for you?")
        onNote("phone: call over")
        line.send(.hangup)
    }

    private func begin() { inCall = true; flag.set(true); onStatus(.inCall); onCall(true) }
    private func end() { inCall = false; flag.set(false); onCall(false); onStatus(registered ? .ready : .off) }

    private func connected(within seconds: TimeInterval) async -> Bool {
        let end = now().addingTimeInterval(seconds)
        while true {
            let left = end.timeIntervalSince(now())
            guard left > 0, let e = await box.next(timeout: left) else { return false }
            if case .state(let s, _) = e { if s == "connected" { return true }; if s == "ended" { return false } }
        }
    }

    private func converse(opening: String?, reading: [String] = [], ask: (question: String, fallback: WatchAnswer, every: TimeInterval, done: Report)? = nil,
                          picked: Report? = nil) async {
        // Whatever happens next, they picked up: without a question that is all there is to tell.
        defer { picked?.send(.pickedUp(ask?.fallback)) }
        if ask == nil { picked?.send(.pickedUp(nil)) }
        let began = now()
        var quiet = 0, cutIn = false
        // The sound path is only just open when the call connects: speaking at once loses her first words.
        if opening != nil, limits.settle > 0 { try? await Task.sleep(for: .seconds(limits.settle)) }
        if let opening {
            // Her opening line is short and plays to the end: "Hello?" on picking up must not cut her off.
            switch await speak(opening, cuttable: false) {
            case .failed: onNote("phone: ended while it was speaking (hung up, or its line couldn't be played)"); return
            case .cut: onNote("phone: you talked over it"); cutIn = true
            case .done: break
            }
        }
        // Then the rest, a piece at a time, so it sounds clear. It plays to the end: her own voice echoing back from a
        // phone on speaker was taken for the owner talking and stopped it after a second, leaving silence. Hanging up stops it.
        if !cutIn {
            for piece in reading where await speak(piece, cuttable: false) == .failed {
                onNote("phone: ended while it was reading"); return
            }
        }
        // "Is that enough, or should I keep checking?", read in code; no clear answer takes the watch's default.
        if let ask {
            var answer: WatchAnswer?
            for n in 0..<2 where answer == nil {
                guard await speak(n == 0 ? ask.question : WatchAsk.again) else { return }
                line.send(.listen(maxWaitMs: 9000, endSilenceMs: 900))
                guard case .event(.heard(let wav, _)) = await wait(20, { if case .heard = $0 { return true }; return false }) else { return }
                guard let wav else { continue }
                let text = (try? await transcribe(audio.samples(wav))) ?? ""
                audio.discard(wav)
                answer = WatchAsk.read(text)
            }
            let a = answer ?? ask.fallback
            onNote(answer == nil ? "phone: no clear answer to keep going, so the usual" : "phone: you answered keep going or stop")
            ask.done.send(.pickedUp(a))
            guard await speak(WatchAsk.reply(a, every: ask.every)) else { return }
        }
        while !stopped, now().timeIntervalSince(began) < limits.maxCallSeconds {
            if !cutIn { line.send(.listen(maxWaitMs: 12000, endSilenceMs: 900)) }
            cutIn = false
            guard case .event(.heard(let wav, _)) = await wait(30, { if case .heard = $0 { return true }; return false }) else { onNote("phone: ended, the line dropped or went silent while she listened"); return }
            guard let wav else {
                onNote("phone: heard nothing from you")
                quiet += 1
                if quiet >= limits.quietTurns { _ = await speak("I'll let you go. Call me any time. Bye!"); break }
                if !(await speak("Are you still there?")) { return }
                continue
            }
            quiet = 0
            let text = ((try? await transcribe(audio.samples(wav))) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            audio.discard(wav)
            onNote(text.count < 2 ? "phone: heard a sound but no words" : "phone: heard you")
            if text.count < 2 { continue }
            if Self.isGoodbye(text) { _ = await speak("Okay, bye!"); break }
            beforeTurn()
            let out = await Self.$onPhoneTurn.withValue(true) { await brain.reply(to: text, image: nil, onEvent: { _ in }) }
            let answer = out.finalText.trimmingCharacters(in: .whitespacesAndNewlines)
            switch await speak(Self.forPhone(answer.isEmpty ? "Sorry, I couldn't do that." : answer), cuttable: true) {
            case .failed: onNote("phone: ended, the answer couldn't be played"); return
            case .cut: onNote("phone: you talked over it"); cutIn = true
            case .done: break
            }
        }
        line.send(.hangup)
        _ = await wait(5) { _ in false }
    }

    /// A yes or no on the call, for things the owner must approve while away from the Mac.
    /// nil when there is no call. Silence or anything unclear counts as no.
    public func askYesNo(_ question: String) async -> Bool? {
        guard inCall, Self.onPhoneTurn else { return nil }
        for n in 0..<2 {
            guard await speak(n == 0 ? question : "Sorry, I didn't catch that. Yes or no?") else { return false }
            line.send(.listen(maxWaitMs: 9000, endSilenceMs: 900))
            guard case .event(.heard(let wav, _)) = await wait(20, { if case .heard = $0 { return true }; return false }) else { return false }
            guard let wav else { continue }
            let text = (try? await transcribe(audio.samples(wav))) ?? ""
            audio.discard(wav)
            switch ControlWord.detect(text, awaitingAnswer: true) {
            case .yes?: return true
            case .no?, .stop?: return false
            case nil: continue
            }
        }
        return false
    }

    // MARK: Pieces

    private enum Got { case event(PhoneEvent), ended, timeout }

    private func wait(_ seconds: TimeInterval, _ match: (PhoneEvent) -> Bool) async -> Got {
        let end = now().addingTimeInterval(seconds)
        while true {
            let left = end.timeIntervalSince(now())
            if left <= 0 { return .timeout }
            guard let e = await box.next(timeout: left) else { return box.isClosed ? .ended : .timeout }
            if case .state(let s, let why) = e, s == "ended" { onNote("phone: the line ended (\(why.isEmpty ? "no reason given" : why))"); return .ended }
            if case .error(let m) = e { onNote("phone: the call engine reported: \(m)") }
            if match(e) { return .event(e) }
        }
    }

    private enum Spoken { case done, cut, failed }

    /// Says `text` in Almost Human's voice and waits until it has played. With `cuttable`, the caller talking over her stops her.
    private func speak(_ text: String, cuttable: Bool) async -> Spoken {
        guard let data = try? await synth.audio(for: text), let path = try? audio.playable(data) else { return .failed }
        defer { audio.discard(path) }
        line.send(cuttable ? .sayCuttable(wav: path, endSilenceMs: 900) : .say(wav: path))
        let r = await wait(30 + TimeInterval(text.count) / 8, { if case .spoke(let w) = $0 { return w == path }; if case .cutin = $0 { return cuttable }; return false })
        guard case .event(let e) = r else { return .failed }
        return e == .cutin ? .cut : .done
    }

    private func speak(_ text: String) async -> Bool { await speak(text, cuttable: false) != .failed }

    static func isGoodbye(_ text: String) -> Bool {
        let t = String(text.lowercased().map { $0.isLetter || $0 == "'" ? $0 : " " }).split(separator: " ").joined(separator: " ")
        if t.contains("goodbye") || t.contains("hang up") { return true }
        return ["bye", "bye bye", "that's all", "that is all", "thanks bye", "thank you bye", "okay bye", "ok bye"].contains(t)
    }

    /// Short and plain: no marks the voice would read out, and not more than a few sentences.
    static func forPhone(_ text: String) -> String {
        var t = text
        for mark in ["**", "__", "`", "#", "*"] { t = t.replacingOccurrences(of: mark, with: "") }
        t = t.split(whereSeparator: \.isNewline).joined(separator: ". ")
        t = t.split(separator: " ").filter { !$0.hasPrefix("http") }.joined(separator: " ")
        guard t.count > 450 else { return t }
        let cut = t.prefix(450)
        if let i = cut.lastIndex(where: { ".!?".contains($0) }) { return String(cut[...i]) }
        return String(cut)
    }
}

/// Tells a call's result once, however many ways the call ends.
final class Report: @unchecked Sendable {
    private let lock = NSLock()
    private var to: (@Sendable (CallOutcome) -> Void)?
    init(_ to: (@Sendable (CallOutcome) -> Void)?) { self.to = to }
    func send(_ o: CallOutcome) {
        let f: (@Sendable (CallOutcome) -> Void)? = lock.withLock { defer { to = nil }; return to }
        f?(o)
    }
}

final class CallFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false
    var value: Bool { lock.withLock { on } }
    func set(_ v: Bool) { lock.withLock { on = v } }
}
