import Foundation
import Testing
import AlmostHumanCore
@testable import AlmostHumanMac

/// The mic that listens while she talks: says its one utterance once, then stays quiet.
final class FakeEar: InterruptEar, @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private var speak: Bool
    private(set) var starts = 0, stops = 0
    var on: Bool { lock.withLock { task != nil } }
    var broken = false
    /// Opening the real mic takes a moment, and restarts the speakers.
    var opening: Duration = .zero
    /// When the one utterance comes, in chunks (about 10 ms each) after opening.
    var talksAt = 20
    init(speaks: Bool) { speak = speaks }

    func start(_ onChunk: @escaping @Sendable ([Float]) -> Void) async throws {
        if broken { throw MicError(errorDescription: "no") }
        try? await Task.sleep(for: opening)
        lock.withLock {
            starts += 1
            let talk = speak; speak = false
            task = Task {
                let loud = [Float](repeating: 0.2, count: 1600), quiet = [Float](repeating: 0, count: 1600)
                var i = 0
                while !Task.isCancelled {
                    onChunk(talk && i >= self.talksAt && i < self.talksAt + 6 ? loud : quiet)
                    i += 1
                    try? await Task.sleep(for: .milliseconds(10))
                }
            }
        }
    }

    func stop() async { lock.withLock { stops += 1; task?.cancel(); task = nil } }
}

@MainActor
private func make(ear: FakeEar, transcripts: [String], brain: FakeBrain, utterances: Int = 1, clip: Duration = .milliseconds(150), on: Bool = true, settle: TimeInterval = 0)
    -> (TurnCoordinator, FakeMic, FakeOut) {
    let mic = FakeMic(utterances: utterances), out = FakeOut(clip: clip)
    let c = TurnCoordinator(mic: mic, transcriber: FakeTranscriber(transcripts), speech: SpeechQueue(synth: FakeSynth(), out: out), brain: brain,
                            detector: { SilenceDetector(endSilence: 0.2, maxNoSpeech: 0.5) },
                            ear: ear, mayInterrupt: { on }, settle: settle)
    return (c, mic, out)
}

@MainActor
private func waitUntil(_ seconds: Double = 10, _ cond: () -> Bool) async {
    let end = Date().addingTimeInterval(seconds)
    while !cond(), Date() < end { try? await Task.sleep(for: .milliseconds(10)) }
}

private let long: [TurnEvent] = [.text(String(repeating: "The first board is quiet and cheap. ", count: 12))]

@Test func whatCountsAsCuttingIn() {
    let said = "The first board is quiet and cheap."
    for noise in ["", "um", "-", "Japan", "thank you", "the first board is quiet", "(music)", "[BLANK_AUDIO]"] {
        #expect(Interruption.read(noise, saying: said) == .carryOn, "\(noise)")
    }
    for halt in ["stop", "Wait.", "hold on", "Almost Human, stop", "cancel", "Cancel that."] { #expect(Interruption.read(halt, saying: said) == .stop, "\(halt)") }
    #expect(Interruption.read("compare it with the second one", saying: said) == .words("compare it with the second one"))
    #expect(Interruption.read("is it cheaper than mine", saying: said) == .words("is it cheaper than mine"))
}

@MainActor @Test func talkingOverHerStopsTheRestAndIsAnswered() async {
    let ear = FakeEar(speaks: true), brain = FakeBrain(events: long)
    let (c, _, out) = make(ear: ear, transcripts: ["tell me", "compare it with the second one"], brain: brain, clip: .seconds(2))
    c.summon()
    await waitUntil { brain.asked.count == 2 }
    #expect(brain.asked == ["tell me", "compare it with the second one"])
    #expect(brain.cutOff.first?.contains("first board") == true)
    #expect(out.paused >= 1)
    c.dismiss()
    await waitUntil { !ear.on }
    #expect(!ear.on)
}

@MainActor @Test func noiseOnlyPausesHerAndSheCarriesOn() async {
    let ear = FakeEar(speaks: true), brain = FakeBrain(events: long)
    let (c, mic, out) = make(ear: ear, transcripts: ["tell me", "Japan"], brain: brain, clip: .milliseconds(400))
    c.summon()
    await waitUntil { mic.starts >= 2 }
    #expect(brain.asked == ["tell me"])
    #expect(out.paused >= 1 && out.resumed >= 1)
    #expect(!ear.on)   // off again once she has finished
    #expect(c.state == .listening)
}

@MainActor @Test func stopWhileTalkingOverHerJustListens() async {
    let ear = FakeEar(speaks: true), brain = FakeBrain(events: long)
    let (c, mic, _) = make(ear: ear, transcripts: ["tell me", "stop"], brain: brain, clip: .seconds(2))
    c.summon()
    await waitUntil { mic.starts >= 2 }
    #expect(brain.asked == ["tell me"] && c.state == .listening && !ear.on)
}

@MainActor @Test func switchedOffTheSecondMicNeverStarts() async {
    let ear = FakeEar(speaks: true), brain = FakeBrain(events: long)
    let (c, mic, _) = make(ear: ear, transcripts: ["tell me"], brain: brain, on: false)
    c.summon()
    await waitUntil { mic.starts >= 2 }
    #expect(ear.starts == 0)
}

@MainActor @Test func aSecondMicThatFailsChangesNothing() async {
    let ear = FakeEar(speaks: false); ear.broken = true
    let brain = FakeBrain(events: long)
    let (c, mic, out) = make(ear: ear, transcripts: ["tell me"], brain: brain)
    c.summon()
    await waitUntil { mic.starts >= 2 }
    #expect(!out.played.isEmpty && c.state == .listening)
}

@MainActor @Test func rightShiftWhileSheSpeaksTurnsBothMicsOff() async {
    let ear = FakeEar(speaks: false), brain = FakeBrain(events: long)
    let (c, mic, out) = make(ear: ear, transcripts: ["tell me"], brain: brain, clip: .seconds(5))
    c.summon()
    await waitUntil { ear.on && out.isPlaying }
    c.toggle()
    await waitUntil { !ear.on }
    let before = mic.starts
    try? await Task.sleep(for: .seconds(1))
    #expect(c.state == .hidden && !ear.on && mic.starts == before)
}

// Owner's OK 2026-12-14: opened while she thinks, because opening it restarts the speakers. Rewritten 2026-12-16 on
// the owner's "start" (steering like Skydive): what it hears while she works is no longer thrown away. A one-word
// sound still can't stop the job (BUG-01).
@MainActor @Test func theSecondMicOpensWhileSheThinksAndAStrayWordIsLetGo() async {
    let ear = FakeEar(speaks: true), brain = FakeBrain(events: [.text("On it. ")], delay: .seconds(1))
    let (c, mic, out) = make(ear: ear, transcripts: ["do the job", "Japan"], brain: brain)
    c.summon()
    await waitUntil { ear.on }
    #expect(c.state == .thinking)
    await waitUntil { mic.starts >= 2 }
    #expect(brain.asked == ["do the job"] && out.paused == 0 && !out.played.isEmpty && !ear.on && !brain.cancelled)
}

// Owner's "start", 2026-12-16: "stop" while she works stops the job, as Right Shift would.
@MainActor @Test func stopWhileSheWorksStopsTheJob() async {
    for word in ["stop", "cancel"] {
        let ear = FakeEar(speaks: true), brain = FakeBrain(events: [.text("On it. ")], delay: .seconds(3))
        let (c, _, _) = make(ear: ear, transcripts: ["do the job", word], brain: brain)
        c.summon()
        await waitUntil { brain.cancelled }
        #expect(brain.cancelled, "\(word)")
        #expect(brain.asked == ["do the job"], "\(word)")
        c.dismiss()
    }
}

// BUG-01: a stop too short to tell whose voice it is (a television's "wait") never ends a job.
@MainActor @Test func aStopThatMightNotBeTheOwnerLeavesTheJobRunning() async {
    let ear = FakeEar(speaks: true), brain = FakeBrain(events: [.text("On it. ")], delay: .seconds(1))
    let (c, mic, out) = make(ear: ear, transcripts: ["do the job", "wait"], brain: brain)
    c.voiceWhileWorking = { _ in .unsure }
    c.summon()
    await waitUntil { mic.starts >= 2 }
    #expect(!brain.cancelled && !out.played.isEmpty && brain.asked == ["do the job"])
}

// The owner's words while she works go into the job, not a second request.
@MainActor @Test func theOwnersWordsWhileSheWorksSteerTheJob() async {
    let ear = FakeEar(speaks: true), brain = FakeBrain(events: [.text("On it. ")], delay: .seconds(1))
    brain.takesSteers = true
    let (c, mic, _) = make(ear: ear, transcripts: ["find me a laptop", "make it the cheapest one"], brain: brain)
    c.summon()
    await waitUntil { mic.starts >= 2 }
    #expect(brain.steered == ["make it the cheapest one"])
    #expect(brain.asked == ["find me a laptop"] && !brain.cancelled)
    c.dismiss()
}

// Another voice (a friend, the TV) is let go while she keeps working.
@MainActor @Test func anotherVoiceWhileSheWorksIsLetGo() async {
    let ear = FakeEar(speaks: true), brain = FakeBrain(events: [.text("On it. ")], delay: .seconds(1))
    brain.takesSteers = true
    let (c, mic, _) = make(ear: ear, transcripts: ["find me a laptop", "did you see the match yesterday"], brain: brain)
    // The owner asks; then someone else talks.
    let checks = Counter()
    c.voiceGate = { _ in checks.next() == 1 }
    c.summon()
    await waitUntil { mic.starts >= 2 }
    #expect(checks.count >= 2)
    #expect(brain.steered.isEmpty && brain.asked == ["find me a laptop"] && !brain.cancelled)
    c.dismiss()
}

// Words she couldn't take in before the job ended are the next request, once.
@MainActor @Test func wordsTooLateForTheJobAreTheNextRequestOnce() async {
    let ear = FakeEar(speaks: true), brain = FakeBrain(events: [.text("On it. ")], delay: .seconds(1))
    brain.takesSteers = true
    brain.leftover = ["and add milk too"]
    let (c, _, _) = make(ear: ear, transcripts: ["make a shopping list", "and add milk too"], brain: brain, utterances: 2)
    c.summon()
    await waitUntil { brain.asked.count >= 2 }
    try? await Task.sleep(for: .milliseconds(800))
    #expect(brain.asked == ["make a shopping list", "and add milk too"])
    c.dismiss()
}

// A brain that can't take words mid-task (not the real one) still gets them, as the next request.
@MainActor @Test func wordsABrainCantTakeMidTaskComeNext() async {
    let ear = FakeEar(speaks: true), brain = FakeBrain(events: [.text("On it. ")], delay: .seconds(1))
    let (c, _, _) = make(ear: ear, transcripts: ["make a shopping list", "and add milk too"], brain: brain, utterances: 2)
    c.summon()
    await waitUntil { brain.asked.count >= 2 }
    try? await Task.sleep(for: .milliseconds(800))
    #expect(brain.asked == ["make a shopping list", "and add milk too"])
    c.dismiss()
}

@MainActor @Test func sheNeverStartsTalkingWhileTheSecondMicIsStillOpening() async {
    let ear = FakeEar(speaks: false), brain = FakeBrain(events: long)
    ear.opening = .milliseconds(400)
    let (c, _, out) = make(ear: ear, transcripts: ["tell me"], brain: brain, clip: .seconds(2))
    c.summon()
    await waitUntil { out.isPlaying }
    #expect(ear.on)
    c.dismiss()
    await waitUntil { !ear.on }
    #expect(!ear.on)
}

// Real mics, 2026-12-14: with the mic already open, the start of her own voice can get through before the echo
// cancelling has caught up.
@MainActor @Test func theFirstMomentOfHerOwnVoiceNeverPausesHer() async {
    let ear = FakeEar(speaks: true), brain = FakeBrain(events: long)
    let (c, mic, out) = make(ear: ear, transcripts: ["tell me", "stop"], brain: brain, clip: .milliseconds(600), settle: 1)
    c.summon()
    await waitUntil { mic.starts >= 2 }
    #expect(out.paused == 0 && brain.asked == ["tell me"])
    c.dismiss()
}

/// Making the first sound takes a moment, as the real voice does.
private struct SlowSynth: Synthesizer {
    func prepare() async throws {}
    func audio(for text: String) async throws -> Data { try await Task.sleep(for: .milliseconds(800)); return Data(text.utf8) }
}

@MainActor @Test func herFirstMomentIsCountedFromWhenSheIsHeard() async {
    let ear = FakeEar(speaks: true); ear.talksAt = 110   // over a second after opening, but just after her voice starts
    let mic = FakeMic(utterances: 1), out = FakeOut(clip: .seconds(2)), brain = FakeBrain(events: [.text("Here is the comparison. ")])
    let c = TurnCoordinator(mic: mic, transcriber: FakeTranscriber(["tell me", "stop"]), speech: SpeechQueue(synth: SlowSynth(), out: out), brain: brain,
                            detector: { SilenceDetector(endSilence: 0.2, maxNoSpeech: 0.5) }, ear: ear, settle: 1)
    c.summon()
    await waitUntil { mic.starts >= 2 }
    #expect(out.paused == 0 && brain.asked == ["tell me"])
    c.dismiss()
}

@MainActor @Test func aYesOrNoIsNeverHeardWithBothMicsOpen() async {
    let ear = FakeEar(speaks: false), brain = FakeBrain(events: [.text("Done. ")], delay: .seconds(4))
    let (c, mic, _) = make(ear: ear, transcripts: ["send it"], brain: brain)
    mic.playing = { ear.on }   // noted at each start of the ordinary mic
    c.summon()
    await waitUntil { ear.on }
    _ = await c.ask("Shall I?")
    #expect(mic.starts == 2 && !mic.startedWhilePlaying)
    await waitUntil { ear.on }   // ready again before she says the rest
    #expect(ear.on)
    c.dismiss()
}

@MainActor @Test func sheTellsAResultFromHiddenListensOnceAndGoes() async {
    let ear = FakeEar(speaks: false), brain = FakeBrain(events: [])
    let (c, mic, out) = make(ear: ear, transcripts: [], brain: brain, utterances: 0)
    #expect(c.tell("Your research is done. The first board is quiet."))
    await waitUntil { c.state == .hidden && mic.starts >= 1 }
    #expect(out.played.joined().contains("first board"))
    #expect(c.state == .hidden && mic.starts == 1 && !ear.on)
}

@MainActor @Test func aResultToldCanBeTalkedOver() async {
    let ear = FakeEar(speaks: true), brain = FakeBrain(events: [.text("Here is the comparison.")])
    let (c, _, _) = make(ear: ear, transcripts: ["compare it with the second one"], brain: brain, utterances: 0, clip: .seconds(2))
    #expect(c.tell("Your research is done. The first board is quiet."))
    await waitUntil { !brain.asked.isEmpty }
    #expect(brain.asked == ["compare it with the second one"])
    c.dismiss()
}

@MainActor @Test func sheDoesNotTellOverTheOwnerOrHerself() async {
    let brain = FakeBrain(events: [.text("x")], delay: .seconds(2))
    let (c, _, _) = make(ear: FakeEar(speaks: false), transcripts: ["hello"], brain: brain)
    c.summon()
    await waitUntil { c.state == .thinking }
    #expect(!c.tell("news"))
    c.dismiss()
}

/// A tenth of a second of sound at that loudness.
private func chunk(_ level: Float) -> [Float] { [Float](repeating: level, count: 1600) }

// BUG-46: levels measured on a Mac with built-in speakers, in a room with a steady noise while she talked.
@Test func aSteadyRoomNoiseAndLeftoverEchoNeverCountAsCuttingIn() {
    var detector = CutInDetector()
    let room: [Float] = [0.017, 0.022, 0.015, 0.030, 0.035, 0.018, 0.012, 0.033, 0.036, 0.020, 0.056, 0.016, 0.024]
    for i in 0..<600 { #expect(detector.feed(chunk(room[(i * 7 + i / 13) % room.count])) == nil, "chunk \(i)") }
}

@Test func aVoiceOverThatNoiseIsHeardAndSoIsItsEnd() {
    var detector = CutInDetector()
    for i in 0..<40 { _ = detector.feed(chunk(i % 3 == 0 ? 0.030 : 0.020)) }
    let spoken = (0..<10).compactMap { _ in detector.feed(chunk(0.09)) }
    #expect(spoken == [.speechStarted])
    let after = (0..<15).compactMap { _ in detector.feed(chunk(0.022)) }
    #expect(after == [.utteranceEnded])
}

@Test func inAQuietRoomAnOrdinaryVoiceIsEnough() {
    var detector = CutInDetector()
    for _ in 0..<20 { _ = detector.feed(chunk(0.006)) }
    #expect((0..<5).compactMap { _ in detector.feed(chunk(0.035)) } == [.speechStarted])
}

// Told something while resting on screen, she goes back to resting, not to a mic that stays on.
@MainActor @Test func sheTellsAResultWhileRestingAndRestsAgain() async {
    let (c, mic, _) = make(ear: FakeEar(speaks: false), transcripts: [], brain: FakeBrain(events: []), utterances: 0)
    c.summon(); c.rest()
    #expect(c.tell("Here's what I found."))
    await waitUntil { mic.starts == 2 && c.state == .idle }
    try? await Task.sleep(for: .milliseconds(100))
    #expect(c.state == .idle && mic.starts == 2)
}

// Opening the second mic takes about a second, so a short reply doesn't get one.
@MainActor @Test func aShortReplyIsNotWorthTheSecondMic() async {
    let ear = FakeEar(speaks: false), out = FakeOut(clip: .milliseconds(100))
    let c = TurnCoordinator(mic: FakeMic(utterances: 0), transcriber: FakeTranscriber([]), speech: SpeechQueue(synth: FakeSynth(), out: out),
                            brain: FakeBrain(events: []), detector: { SilenceDetector(endSilence: 0.2, maxNoSpeech: 0.5) }, ear: ear, leastToInterrupt: 60)
    #expect(c.tell("Done."))
    await waitUntil { c.state == .hidden }
    #expect(ear.starts == 0)
}

// BUG-46: in a noisy room the ordinary mic never reports silence; a told result must still not keep her open.
@MainActor @Test func aToldResultFollowedOnlyByNoiseLetsHerGo() async {
    let mic = FakeMic(utterances: 1)
    let c = TurnCoordinator(mic: mic, transcriber: FakeTranscriber([""]), speech: SpeechQueue(synth: FakeSynth(), out: FakeOut(clip: .milliseconds(100))),
                            brain: FakeBrain(events: []), detector: { SilenceDetector(endSilence: 0.2, maxNoSpeech: 5) })
    #expect(c.tell("Here's what I found."))
    await waitUntil { c.state == .hidden }
    #expect(c.state == .hidden && mic.starts == 1)
}

@Test func soundNotesAreNotWordsForTheOrdinaryEars() {
    for note in ["*Soul music*", "[MUSIC]", "(coughs)", "*Soul-lap*", " *Rain* "] {
        #expect(TurnCoordinator.withoutSoundNotes(note).isEmpty)
    }
    #expect(TurnCoordinator.withoutSoundNotes("Hello *music* how are you") == "Hello how are you")
}

/// Says yes the first time (the owner's request) and no after (another voice talking over her).
private final class FirstVoiceOnly: @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    func check() -> Bool { lock.withLock { calls += 1; return calls == 1 } }
}

// Owner's OK, 2026-12-16: someone else talking over her (a television, another person) neither cuts her off nor
// starts a request. The owner's own voice still does (talkingOverHerStopsTheRestAndIsAnswered).
@MainActor @Test func anotherVoiceTalkingOverHerIsNotTakenAsARequest() async {
    let ear = FakeEar(speaks: true), brain = FakeBrain(events: long)
    let (c, mic, out) = make(ear: ear, transcripts: ["tell me", "compare it with the second one"], brain: brain, clip: .milliseconds(400))
    let voice = FirstVoiceOnly()
    c.voiceGate = { _ in voice.check() }
    c.summon()
    await waitUntil { mic.starts >= 2 }
    #expect(brain.asked == ["tell me"])
    #expect(out.resumed >= 1)
    c.dismiss()
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    var count: Int { lock.withLock { n } }
    func next() -> Int { lock.withLock { n += 1; return n } }
}

// A short "stop" that matches the owner's voice ends the job; a long remark in another voice never steers it.
@MainActor @Test func theOwnersShortStopCountsAndAnotherVoiceNeverSteers() async {
    let ear = FakeEar(speaks: true), brain = FakeBrain(events: [.text("On it. ")], delay: .seconds(3))
    let (c, _, _) = make(ear: ear, transcripts: ["do the job", "stop"], brain: brain)
    c.voiceWhileWorking = { _ in .owner }
    c.summon()
    await waitUntil { brain.cancelled }
    #expect(brain.cancelled)
    c.dismiss()

    let ear2 = FakeEar(speaks: true), brain2 = FakeBrain(events: [.text("On it. ")], delay: .seconds(1))
    brain2.takesSteers = true
    let (c2, mic2, _) = make(ear: ear2, transcripts: ["find me a laptop", "make it the cheapest one"], brain: brain2)
    c2.voiceWhileWorking = { _ in .other }
    c2.summon()
    await waitUntil { mic2.starts >= 2 }
    #expect(brain2.steered.isEmpty && !brain2.cancelled)
    c2.dismiss()
}
