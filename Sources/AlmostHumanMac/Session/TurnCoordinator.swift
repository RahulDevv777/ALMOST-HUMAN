import Foundation
import AlmostHumanCore

public enum AssistantState: Equatable, Sendable {
    /// idle: on screen, resting, waiting for "Hey Almost Human" (or a click) to listen again.
    case hidden, idle, listening, thinking, speaking
    case error(String)
}

/// Almost Human's thinking, as the coordinator sees it: one owner message in, events while it works, an outcome.
public protocol Brain: Sendable {
    func reply(to text: String, image: ImageData?, onEvent: @escaping @Sendable (TurnEvent) -> Void) async -> TurnOutcome
    /// The owner cut in while she was saying this.
    func cutIn(during saying: String)
    /// The owner said this while she was working: she takes it in at her next step, without starting again.
    /// False when this brain can't take words mid-task: they are then kept for the next request.
    func steer(_ words: String) -> Bool
    /// Steering words she never got to take in, because the work had finished: they become the next request.
    func unusedSteers() -> [String]
}

extension Brain {
    public func cutIn(during saying: String) {}
    public func steer(_ words: String) -> Bool { false }
    public func unusedSteers() -> [String] { [] }
}

/// Whose voice something heard while she works was. `unsure`: too little voice to tell.
public enum VoiceVerdict: Sendable, Equatable { case owner, unsure, other }

/// What the second mic hears goes nowhere until she is listening for a cut-in: it is opened early.
private final class EarFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var to: AsyncStream<[Float]>.Continuation?
    func listen(_ c: AsyncStream<[Float]>.Continuation?) { lock.withLock { to = c } }
    func send(_ chunk: [Float]) { _ = lock.withLock { to?.yield(chunk) } }
}

/// The words of what was said before a pause, written down while she keeps listening (M1).
final class FirstWords: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    private var value: (text: String, isOwner: Bool)??
    var task: Task<(text: String, isOwner: Bool)?, Never>?
    /// nil while still being written down; .some(nil) when it failed.
    var result: (text: String, isOwner: Bool)?? { lock.withLock { done ? value : nil } }
    func set(_ r: (text: String, isOwner: Bool)?) { lock.withLock { value = .some(r); done = true } }
}

/// Ties ears, brain and voice together: listen, think, speak, listen again, and stop the moment the
/// owner says so. The ordinary mic is never on while Almost Human is speaking; only the echo-cancelled `ear` is, so the owner
/// can cut in without her hearing herself.
@MainActor
public final class TurnCoordinator: ObservableObject {
    @Published public private(set) var state: AssistantState = .hidden
    @Published public private(set) var heard = ""
    /// Her ears are open and audio is arriving (the cleaned mic takes about 0.9 s to open).
    @Published public private(set) var micReady = false
    @Published public private(set) var reply = ""
    @Published public private(set) var chips: [String] = []
    /// Mic loudness 0…1 while listening, for the orb.
    @Published public private(set) var level: Float = 0

    private let mic: MicSource
    private let transcriber: Transcriber
    private let speech: SpeechQueue
    private let brain: Brain
    private let makeDetector: () -> SilenceDetector
    /// Ordinary listening uses Apple's voice cleanup (owner, 2026-12-11). Yes/no answers keep the quick plain mic.
    private let cleanMic: Bool
    /// Asked with what was just said; false means it wasn't the owner's voice and she stays silent (owner's OK in
    /// words, 2026-12-11: voice ID). nil: everyone is answered. It must say true when unsure.
    public var voiceGate: (@Sendable ([Float]) async -> Bool)?

    private var session = 0
    private var micOn = false
    private var micTask: Task<Void, Never>?
    private var current: Task<Void, Never>?

    /// Whole transcripts that are noise, not a request (fillers, and what Whisper "hears" in silence).
    private static let fillers: Set<String> = ["", "uh", "um", "hmm", "mm", "ah", "blank_audio", "silence", "you", "bye",
                                               "thank you", "thanks", "thanks for watching", "thank you for watching", "music"]
    /// What the ears write for sounds that aren't words, such as "*Soul music*", "[MUSIC]" or "(coughs)", taken out.
    /// Music or a television in the room is not the owner talking.
    nonisolated static func withoutSoundNotes(_ raw: String) -> String {
        raw.replacingOccurrences(of: #"\[[^\]]*\]|\([^)]*\)|\*[^*]*\*"#, with: " ", options: .regularExpression)
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Bumped whenever Almost Human is stopped: anything from the stopped turn may no longer speak.
    private var turnID = 0

    /// The second mic, on while she thinks and talks; nil, or switched off, means she can't be talked over.
    private let ear: InterruptEar?
    public var mayInterrupt: @MainActor () -> Bool
    private var earStream: AsyncStream<[Float]>.Continuation?
    private var earID = 0
    private var earHearing = false
    private let feed = EarFeed()
    private var earWanted = false
    /// The last opening or closing asked for, done in order. True when it left the mic open.
    private var earWork: Task<Bool, Never>?
    /// The owner has started saying something to the ordinary mic.
    private var hearing = false
    /// Where she was before opening herself to tell something: if nothing is said back, she goes there again.
    private var afterSilence: AssistantState?
    /// Fewer characters than this left to say isn't worth opening the second mic for: it takes about a second.
    private let leastToInterrupt: Int

    /// Her first moments of speech aren't listened to: the echo cancelling hasn't caught up yet.
    private let settle: TimeInterval

    public init(mic: MicSource, transcriber: Transcriber, speech: SpeechQueue, brain: Brain,
                idleTimeout: TimeInterval = 8, detector: (() -> SilenceDetector)? = nil,
                ear: InterruptEar? = nil, mayInterrupt: @escaping @MainActor () -> Bool = { true }, leastToInterrupt: Int = 0,
                cleanMic: Bool = false, settle: TimeInterval = 1) {
        self.settle = settle
        self.cleanMic = cleanMic
        self.leastToInterrupt = leastToInterrupt
        self.ear = ear; self.mayInterrupt = mayInterrupt
        self.mic = mic; self.transcriber = transcriber; self.speech = speech; self.brain = brain
        self.makeDetector = detector ?? { Self.defaultDetector(idleTimeout: idleTimeout) }
    }

    /// Her usual listener: 1.1 s of quiet ends what was said, judged against the room's own level so no one has to
    /// set the Mac's input volume (owner, 2026-12-11).
    nonisolated static func defaultDetector(idleTimeout: TimeInterval) -> SilenceDetector {
        SilenceDetector(endSilence: 1.1, maxNoSpeech: idleTimeout, maxUtterance: 20, adaptive: true)
    }

    // MARK: controls

    public func summon() {
        guard state == .hidden || state == .idle || isError else { return }
        session += 1
        heard = ""; reply = ""; chips = []
        afterSilence = nil
        lastTalk = Date(); othersInARow = 0
        startListening()
    }

    public func dismiss() {
        workListen?.cancel(); workListen = nil
        session += 1; turnID += 1
        afterSilence = nil
        current?.cancel(); current = nil
        stopMic()
        let speech = self.speech
        Task { await speech.stop() }
        state = .hidden
        level = 0
    }

    /// Says something she wasn't just asked (a result that has come back), so it can be talked over, then listens.
    /// False if now is a bad moment: she is busy, or the owner is in the middle of saying something.
    public func tell(_ text: String) -> Bool {
        let before = state
        guard state == .hidden || state == .idle || (state == .listening && !hearing) else { return false }
        session += 1; turnID += 1
        current?.cancel()
        stopMic()
        heard = ""; reply = text; chips = []
        state = .speaking
        if before == .hidden || before == .idle { afterSilence = before }
        let s = session, t = turnID
        if text.count >= leastToInterrupt { openEar() }
        current = Task { [weak self] in
            await self?.speak(text, turn: t)
            guard let self, s == self.session, t == self.turnID, !Task.isCancelled else { return }
            let cut = await self.finishSpeaking()
            guard s == self.session, t == self.turnID, !Task.isCancelled else { return }
            await self.carryOn(after: cut)
        }
        return true
    }

    /// Stays on screen but stops listening until "Hey Almost Human" or a click.
    public func rest() {
        stopMic()
        state = .idle
    }

    public func toggle() {
        if state == .hidden { summon() } else { dismiss() }
    }

    /// Stops whatever Almost Human is saying or doing, keeps the bubble, and listens again.
    public func stopTalking() async {
        workListen?.cancel(); workListen = nil
        turnID += 1
        current?.cancel(); current = nil
        await speech.stop()
        guard state != .hidden else { return }
        startListening()
    }

    /// A message typed in the overlay, handled like a spoken one.
    public func submitTyped(_ text: String) async {
        if state == .hidden { session += 1 }
        afterSilence = nil
        stopMic()
        current?.cancel(); current = nil
        await speech.stop()
        handle(text: text)
    }

    private var isError: Bool { if case .error = state { return true }; return false }

    /// Asks a yes/no question out loud and listens once for the answer. nil when the answer wasn't a clear
    /// yes or no (silence, or something else): the card on screen still decides.
    public func ask(_ question: String) async -> Bool? {
        asking = true
        defer { asking = false }
        stopMic()
        _ = await earWork?.value
        let t = turnID
        defer { if t == turnID, state == .thinking || state == .speaking { openEar() } }
        await speech.say(question)
        await speech.finish()
        if Task.isCancelled { return nil }
        var detector = makeDetector()
        var samples: [Float] = []
        let (stream, cont) = AsyncStream.makeStream(of: [Float].self)
        do { try mic.start({ cont.yield($0) }, cleanup: false, ready: {}, failed: { _ in cont.finish() }) } catch { return nil }
        // The mic is shared: anything else that needs it (listening again, a click on the card) ends this.
        micOn = true
        askStream = cont
        var ended = false
        await withTaskCancellationHandler {
            for await chunk in stream {
                samples += chunk
                let e = detector.feed(chunk)
                if e == .utteranceEnded { ended = true; break }
                if e == .gaveUp { break }
            }
        } onCancel: { cont.finish() }
        if askStream != nil { askStream = nil; stopMic() }
        if Task.isCancelled { return nil }
        guard ended, let text = try? await transcriber.transcribe(samples) else { return nil }
        switch ControlWord.detect(text, awaitingAnswer: true) {
        case .yes?: return true
        case .no?, .stop?: return false
        case nil: return nil
        }
    }

    // MARK: listening

    private func startListening() {
        stopMic()
        state = .listening
        let s = session
        var detector = makeDetector()
        var samples: [Float] = []
        let (stream, cont) = AsyncStream.makeStream(of: [Float].self)
        do {
            try mic.start({ cont.yield($0) }, cleanup: cleanMic,
                          ready: { [weak self] in Task { @MainActor in if let self, s == self.session, self.micOn { self.micReady = true } } },
                          failed: { [weak self] why in Task { @MainActor in
                              guard let self, s == self.session, self.micOn else { return }
                              self.stopMic()
                              self.state = .error(why)
                          } })
            micOn = true
        } catch {
            cont.finish()
            state = .error(error.localizedDescription)
            return
        }
        micTask = Task { [weak self] in
            // M1 (owner's OK, 2026-12-15): after a pause her ears stay open while the words are written down. If the
            // owner carries on, or the words so far stop mid-thought, all of it is one request; nothing said in
            // between is lost because the mic never closed.
            var first: (samples: [Float], words: FirstWords)?
            var resumed = false
            for await chunk in stream {
                guard let self, s == self.session, self.micOn else { return }
                self.level = SilenceDetector.rms(chunk)
                samples += chunk
                if let f = first {
                    let event = detector.feed(chunk)
                    if event == .speechStarted { resumed = true; self.hearing = true }
                    if event == .utteranceEnded {
                        self.stopMic()
                        self.transcribe(samples, session: s)
                        return
                    }
                    if resumed { continue }
                    let waitedLong = samples.count - f.samples.count >= Int(self.moreTime * 16_000) || event == .gaveUp
                    guard let got = f.words.result else {
                        if waitedLong { self.stopMic(); self.finish(f.words, session: s); return }
                        continue
                    }
                    if got == nil || waitedLong || !Unfinished.looks(got!.text) {
                        self.stopMic()
                        self.finish(f.words, session: s)
                        return
                    }
                    continue
                }
                switch detector.feed(chunk) {
                case .speechStarted?:
                    self.hearing = true
                case .utteranceEnded?:
                    let words = FirstWords()
                    let part = samples, transcriber = self.transcriber, gate = self.voiceGate
                    words.task = Task {
                        async let mine = gate?(part) ?? true
                        let text = try? await transcriber.transcribe(part)
                        let isOwner = await mine
                        let r = text.map { (text: $0, isOwner: isOwner) }
                        words.set(r)
                        return r
                    }
                    first = (part, words)
                    detector = self.makeDetector()
                case .gaveUp?:
                    // Nothing said for a while: keep listening until Right Shift turns her off.
                    self.goOnListening()
                    return
                default: break
                }
            }
        }
    }

    /// Nothing was said: keep listening, or go back to where she was before she told something.
    private func goOnListening() {
        switch afterSilence {
        case .hidden?: dismiss()
        case .idle?: afterSilence = nil; rest()
        default:
            if let quietFor = restAfter?(), Date().timeIntervalSince(lastTalk) > quietFor {
                NSLog("[almost-human] nothing said for a while: resting")
                dismiss()
                return
            }
            startListening()
        }
    }

    private var askStream: AsyncStream<[Float]>.Continuation?

    private func stopMic() {
        if let a = askStream { askStream = nil; a.finish() }
        if let e = earStream { earStream = nil; e.finish() }
        closeEar()
        hearing = false
        if micOn { mic.stop(); micOn = false }
        if micReady { micReady = false }
        micTask?.cancel(); micTask = nil
        level = 0
    }

    /// How long she waits for more after words that stop mid-thought (M1).
    public var moreTime: TimeInterval = 2

    /// Acts on what was said before the pause, once its words are written down (M1).
    private func finish(_ words: FirstWords, session s: Int) {
        state = .thinking
        current = Task { [weak self] in
            let got = await words.task?.value ?? nil
            guard let self, s == self.session, !Task.isCancelled else { return }
            guard let got else { await self.say(failure: "I couldn't make that out."); return }
            if !got.isOwner { self.turnedAway(); return }
            self.handle(text: got.text)
        }
    }

    // M2 (owner's OK, 2026-12-15): her ears don't stay open for good after she answers. When `restAfter` says how long,
    // she closes them after that long with nothing from the owner, or after three voices in a row that aren't
    // theirs, and goes back to waiting for her name or Right Shift. nil keeps her listening until Right Shift.
    public var restAfter: (@MainActor () -> TimeInterval?)?
    private var lastTalk = Date()
    private var othersInARow = 0

    private func turnedAway() {
        heard = ""
        othersInARow += 1
        if restAfter?() != nil, othersInARow >= 3 {
            othersInARow = 0
            NSLog("[almost-human] only other voices: resting")
            dismiss()
            return
        }
        goOnListening()
    }

    private func transcribe(_ samples: [Float], session s: Int) {
        state = .thinking
        let transcriber = self.transcriber
        let gate = voiceGate
        current = Task { [weak self] in
            do {
                // Whose voice it is is judged while the words are written down, so it costs no extra wait.
                async let mine = gate?(samples) ?? true
                let text = try await transcriber.transcribe(samples)
                let isOwner = await mine
                guard let self, s == self.session, !Task.isCancelled else { return }
                if !isOwner { self.turnedAway(); return }
                self.handle(text: text)
            } catch {
                guard let self, s == self.session else { return }
                await self.say(failure: "I couldn't make that out: \(error.localizedDescription)")
            }
        }
    }

    // MARK: thinking and speaking

    private func handle(text raw: String) {
        let text = Self.withoutSoundNotes(raw)
        let bare = text.lowercased().filter { $0.isLetter || $0 == "_" || $0 == " " }
            .split(separator: " ").joined(separator: " ")
        // Opened only to tell something: one empty listen is enough, noise or not.
        if Self.fillers.contains(bare) { goOnListening(); return }
        if ControlWord.detect(text, awaitingAnswer: false) == .stop {
            Task { await self.stopTalking() }
            return
        }
        afterSilence = nil
        lastTalk = Date(); othersInARow = 0
        heard = text; reply = ""; chips = []
        state = .thinking
        turnID += 1
        openEar()
        let s = session, brain = self.brain, t = turnID
        listenWhileWorking(turn: t)
        current = Task { [weak self] in
            let (events, cont) = AsyncStream.makeStream(of: TurnEvent.self)
            let work = Task { () -> TurnOutcome in
                let o = await brain.reply(to: text, image: nil) { cont.yield($0) }
                cont.finish()
                return o
            }
            let outcome = await withTaskCancellationHandler {
                var chunker = SentenceChunker()
                for await e in events {
                    guard let self, s == self.session, t == self.turnID, !Task.isCancelled else { break }
                    await self.apply(e, chunker: &chunker, turn: t)
                }
                if let self, s == self.session, !Task.isCancelled, let rest = chunker.flush() { await self.speak(rest, turn: t) }
                return await work.value
            } onCancel: {
                work.cancel()
            }
            if let self, t == self.turnID { self.workListen?.cancel(); self.workListen = nil }
            guard let self, s == self.session, t == self.turnID, !Task.isCancelled else { return }
            if outcome.status != .completed {
                self.reply = self.reply.isEmpty ? outcome.finalText : self.reply + " " + outcome.finalText
                await self.speak(outcome.finalText, turn: t)
            }
            let cut = await self.finishSpeaking()
            guard s == self.session, t == self.turnID, !Task.isCancelled else { return }
            // Said while she worked but too late for her to take in: it is the next request.
            let left = self.heldForLater + self.brain.unusedSteers()
            self.heldForLater = []
            if cut == .carryOn, !left.isEmpty { self.handle(text: left.joined(separator: ". ")); return }
            await self.carryOn(after: cut)
        }
    }

    // MARK: being heard while she works (owner's "start", 2026-12-16: like Skydive)

    private var workListen: Task<Void, Never>?
    /// A yes/no question is out: its answer is for the question, not steering.
    private var asking = false
    /// Words heard while she worked that the brain couldn't take in: the next request.
    private var heldForLater: [String] = []
    /// Whose voice it was, heard while she works. A "stop" ends the job only on `.owner`, so a television saying
    /// "wait" can't (BUG-01); words steer unless `.other`. nil: `voiceGate` decides.
    public var voiceWhileWorking: (@Sendable ([Float]) async -> VoiceVerdict)?

    /// While she works, the second mic listens. The owner's own words steer the task she is on, "stop" stops it, and
    /// other voices, noise and filler are let go while she keeps working. Nothing heard here starts a new request
    /// while she is still working.
    private func listenWhileWorking(turn t: Int) {
        workListen?.cancel(); workListen = nil
        heldForLater = []
        guard ear != nil, mayInterrupt() else { return }
        let (stream, cont) = AsyncStream.makeStream(of: [Float].self)
        workListen = Task { [weak self] in
            guard let self, await self.earWork?.value == true, t == self.turnID, !Task.isCancelled else { return }
            self.feed.listen(cont)
            var detector = CutInDetector(), samples: [Float] = [], hearing = false, forNothing = 0, duringQuestion = false
            await withTaskCancellationHandler {
                listening: for await chunk in stream {
                    guard t == self.turnID, !Task.isCancelled else { break }
                    samples += chunk
                    // Until someone speaks, keep only the last second: the start of their first word.
                    if !hearing, samples.count > 16_000 { samples.removeFirst(samples.count - 16_000) }
                    switch detector.feed(chunk) {
                    case .speechStarted?:
                        hearing = true
                        duringQuestion = self.asking
                    case .utteranceEnded?:
                        let heard = samples
                        samples = []; hearing = false
                        // The answer to her question is the question's, not steering.
                        if duringQuestion || self.asking { duringQuestion = false; continue listening }
                        let judge = self.voiceWhileWorking, gate = self.voiceGate
                        async let verdict: VoiceVerdict = judge != nil ? await judge!(heard) : (await gate?(heard) ?? true) ? .owner : .other
                        let text = (try? await self.transcriber.transcribe(heard)) ?? ""
                        let whose = await verdict
                        let isOwner = whose != .other
                        guard t == self.turnID, !Task.isCancelled else { break listening }
                        // Her own voice coming back through the speakers is not the owner.
                        let what = Interruption.read(text, saying: await self.speech.saying)
                        if what == .carryOn || !isOwner {
                            NSLog("[almost-human] heard while working: %@, carrying on", isOwner ? "nothing for her" : "another voice")
                            // A room that keeps sounding like speech is left alone for the rest of this task.
                            forNothing += 1
                            if forNothing >= 5 { NSLog("[almost-human] too noisy to listen while working"); break listening }
                            detector = CutInDetector(strictness: 1 + 0.3 * Float(forNothing))
                            continue listening
                        }
                        if what == .stop {
                            if whose != .owner {
                                NSLog("[almost-human] heard while working: a stop not sure to be you, carrying on")
                                continue listening
                            }
                            NSLog("[almost-human] heard while working: stop")
                            await self.stopTalking()
                            break listening
                        }
                        NSLog("[almost-human] heard while working: %d chars, steering", text.count)
                        self.heard += (self.heard.isEmpty ? "" : " · ") + text
                        if !self.brain.steer(text) { self.heldForLater.append(text) }
                        detector = CutInDetector()
                    default:
                        break
                    }
                }
            } onCancel: { cont.finish() }
        }
    }

    // MARK: being talked over

    private func carryOn(after cut: Interruption) async {
        lastTalk = Date()
        guard cut != .carryOn else { return startListening() }
        let saying = await speech.saying
        let s = session
        await speech.stop()
        guard s == session, !Task.isCancelled else { return }
        brain.cutIn(during: saying)
        if case .words(let words) = cut { handle(text: words) } else { afterSilence = nil; startListening() }
    }

    /// Opens the second mic before she talks: opening it restarts the speakers, which broke a sentence already
    /// playing (2026-12-14, owner's OK).
    private func openEar() {
        guard !earWanted, let ear, mayInterrupt() else { return }
        earWanted = true
        let before = earWork, feed = self.feed
        earWork = Task {
            _ = await before?.value
            do { try await ear.start { feed.send($0) }; return true } catch {
                NSLog("[almost-human] interrupt mic failed: %@", "\(error)")
                return false
            }
        }
    }

    private func closeEar() {
        guard earWanted, let ear else { return }
        earWanted = false
        feed.listen(nil)
        let before = earWork
        earWork = Task { _ = await before?.value; await ear.stop(); return false }
    }

    /// Lets her finish talking, with the second mic listening for the owner to cut in. Only once the thinking is over,
    /// so noise can never cut a job off (BUG-01). Returns what to do about anything heard.
    private func finishSpeaking() async -> Interruption {
        let t = turnID
        guard ear != nil, mayInterrupt(), await speech.isSpeaking, await speech.unsaid >= leastToInterrupt else {
            await speech.finish()
            // Closed only once she is quiet, and not if a newer turn has it now.
            if t == turnID { closeEar(); _ = await earWork?.value }
            return .carryOn
        }
        // Put away while that was checked: the second mic is not opened again (it stayed on after Right Shift, 2026-12-16).
        guard t == turnID, !Task.isCancelled else { return .carryOn }
        let (stream, cont) = AsyncStream.makeStream(of: [Float].self)
        earID += 1
        let id = earID, s = session
        earStream = cont
        openEar()
        guard await earWork?.value == true else {
            earStream = nil
            await speech.finish()
            return .carryOn
        }
        // Not listening until she has been heard for `settle`.
        while settle > 0, await speech.isSpeaking, !Task.isCancelled {
            if let since = await speech.heardSince, Date().timeIntervalSince(since) >= settle { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        // Turned off while the mic was opening.
        guard id == earID, s == session, t == turnID, earStream != nil, !Task.isCancelled else { return .carryOn }
        feed.listen(cont)
        earHearing = false
        let speech = self.speech
        // Ends the listening when she has finished, even if the mic goes silent on us.
        let over = Task { [weak self] in
            await speech.finish()
            if !Task.isCancelled, self?.earHearing != true { cont.finish() }
        }
        var detector = CutInDetector(), samples: [Float] = [], result = Interruption.carryOn
        var forNothing = 0
        var giveUp: Task<Void, Never>?
        await withTaskCancellationHandler {
            for await chunk in stream {
                guard id == earID else { break }
                if !earHearing, !(await speech.isSpeaking) { break }
                samples += chunk
                // Until someone speaks, keep only the last second: the start of their first word.
                if !earHearing, samples.count > 16_000 { samples.removeFirst(samples.count - 16_000) }
                let event = detector.feed(chunk)
                if event == .speechStarted {
                    earHearing = true
                    await speech.pause()
                    // Never left paused for good.
                    giveUp = Task { try? await Task.sleep(for: .seconds(35)); if !Task.isCancelled { cont.finish() } }
                } else if event == .utteranceEnded {
                    giveUp?.cancel()
                    // Whose voice it is, checked while the words are written down (owner's OK, 2026-12-16): a television
                    // or someone else in the room no longer cuts her off or starts a request.
                    let gate = voiceGate, heard = samples
                    async let mine: Bool = gate?(heard) ?? true
                    let text = (try? await transcriber.transcribe(samples)) ?? ""
                    guard id == earID, !Task.isCancelled else { break }
                    result = Interruption.read(text, saying: await speech.saying)
                    if result != .carryOn, !(await mine) {
                        result = .carryOn
                        NSLog("[almost-human] heard while talking: another voice, carrying on")
                    }
                    NSLog("[almost-human] heard while talking: %d chars, %@", text.count, result == .carryOn ? "carrying on" : "stopping")
                    if result != .carryOn { break }
                    await speech.resume()
                    // A room that keeps pausing her for nothing is left alone for the rest of this answer.
                    forNothing += 1
                    if forNothing >= 3 { NSLog("[almost-human] too noisy to listen while talking"); break }
                    detector = CutInDetector(strictness: 1 + 0.4 * Float(forNothing)); samples = []; earHearing = false
                    if !(await speech.isSpeaking) { break }
                }
            }
        } onCancel: { cont.finish() }
        over.cancel(); giveUp?.cancel()
        if id == earID { earStream = nil; earHearing = false }
        if t == turnID { closeEar() }
        _ = await earWork?.value
        if result == .carryOn, id == earID, s == session, !Task.isCancelled {
            await speech.resume()
            await speech.finish()
        }
        return result
    }

    private func apply(_ e: TurnEvent, chunker: inout SentenceChunker, turn: Int) async {
        switch e {
        case .text(let t):
            reply += t
            for sentence in chunker.push(t) { await speak(sentence, turn: turn) }
        case .toolStarted(_, let name):
            chips.append("\(name)…")
        case .toolFinished(_, let name, let status):
            let mark = status == .ok ? "✓" : "✗"
            if let i = chips.lastIndex(of: "\(name)…") { chips[i] = "\(name) \(mark)" } else { chips.append("\(name) \(mark)") }
        case .notice(let n):
            chips.append(n)
        }
    }

    private func speak(_ sentence: String, turn: Int? = nil) async {
        if let turn, turn != turnID || Task.isCancelled { return }
        // Not a word until the second mic is ready.
        _ = await earWork?.value
        if let turn, turn != turnID || Task.isCancelled { return }
        await speech.say(sentence)
        if state == .thinking { state = .speaking }
    }

    private func say(failure: String) async {
        reply = failure
        await speak(failure)
        await speech.finish()
        startListening()
    }
}
