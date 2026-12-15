import Foundation
import Testing
import AlmostHumanCore
@testable import AlmostHumanMac

@MainActor
private func make(utterances: Int, transcripts: [String], brain: FakeBrain, clip: Duration = .milliseconds(20))
    -> (TurnCoordinator, FakeMic, FakeTranscriber, FakeOut) {
    let mic = FakeMic(utterances: utterances)
    let out = FakeOut(clip: clip)
    mic.playing = { out.isPlaying }
    let tr = FakeTranscriber(transcripts)
    let c = TurnCoordinator(mic: mic, transcriber: tr, speech: SpeechQueue(synth: FakeSynth(), out: out), brain: brain,
                            detector: { SilenceDetector(endSilence: 0.2, maxNoSpeech: 0.5) })
    return (c, mic, tr, out)
}

@MainActor
private func waitUntil(_ seconds: Double = 10, _ cond: () -> Bool) async {   // returns as soon as it holds; the room is for a busy machine (BUG-12)
    let end = Date().addingTimeInterval(seconds)
    while !cond(), Date() < end { try? await Task.sleep(for: .milliseconds(10)) }
}

@MainActor @Test func fullTurnSpeaksAndListensAgain() async {
    let brain = FakeBrain(events: [.text("It's ten. "), .text("Nice day.")])
    let (c, mic, _, out) = make(utterances: 1, transcripts: ["what's the time"], brain: brain)
    c.summon()
    await waitUntil { out.played.count == 2 && mic.starts >= 2 }
    #expect(out.played == ["It's ten.", "Nice day."])
    #expect(c.heard == "what's the time")
    #expect(c.reply == "It's ten. Nice day.")
    // She listened again for a follow-up.
    #expect(mic.starts >= 2)
    #expect(c.state == .listening)
}

@MainActor @Test func silenceKeepsListeningUntilRightShift() async {
    let (c, mic, _, _) = make(utterances: 0, transcripts: [], brain: FakeBrain(events: []))
    c.summon()
    await waitUntil { mic.starts >= 3 }
    #expect(mic.starts >= 3)
    #expect(c.state == .listening)
    c.toggle()   // Right Shift turns her off
    #expect(c.state == .hidden)
}

@MainActor @Test func emptyTranscriptIsIgnored() async {
    let brain = FakeBrain(events: [.text("never")])
    let (c, mic, tr, _) = make(utterances: 1, transcripts: ["  um. "], brain: brain)
    c.summon()
    await waitUntil { mic.starts >= 2 }
    #expect(await tr.calls == 1)
    #expect(brain.asked.isEmpty)
}

@MainActor @Test func stopWordStopsWithoutBrain() async {
    let brain = FakeBrain(events: [.text("never")])
    let (c, mic, _, _) = make(utterances: 1, transcripts: ["Stop."], brain: brain)
    c.summon()
    await waitUntil { mic.starts >= 2 }
    #expect(brain.asked.isEmpty)
}

@MainActor @Test func stopWhileSpeakingCancels() async {
    let brain = FakeBrain(events: [.text("Long answer. ")], delay: .seconds(2))
    let (c, _, _, out) = make(utterances: 1, transcripts: ["tell me a story"], brain: brain)
    c.summon()
    await waitUntil { c.state == .thinking && !brain.asked.isEmpty }
    await c.stopTalking()
    await waitUntil { brain.cancelled }
    #expect(brain.cancelled)
    #expect(out.played.isEmpty)
    #expect(c.state == .listening)
}

@MainActor @Test func micPausedWhileSpeaking() async {
    let brain = FakeBrain(events: [.text("One. "), .text("Two. "), .text("Three.")])
    let (c, mic, _, out) = make(utterances: 1, transcripts: ["count"], brain: brain, clip: .milliseconds(60))
    c.summon()
    await waitUntil { out.played.count == 3 && mic.starts >= 2 }
    #expect(mic.starts >= 2)
    #expect(!mic.startedWhilePlaying)
}

@MainActor @Test func failedTurnIsSpoken() async {
    let msg = "nvidia's free limit is used up for now."
    let brain = FakeBrain(events: [], outcome: TurnOutcome(messages: [], finalText: msg, status: .failed(msg)))
    let (c, _, _, out) = make(utterances: 1, transcripts: ["hello"], brain: brain)
    c.summon()
    await waitUntil { out.played == [msg] }
    #expect(out.played == [msg])
    #expect(c.reply == msg)
}

@MainActor @Test func typedTextSkipsTranscription() async {
    let brain = FakeBrain(events: [.text("Hi!")])
    let (c, _, tr, out) = make(utterances: 0, transcripts: [], brain: brain)
    c.summon()
    await c.submitTyped("hi")
    await waitUntil { out.played == ["Hi!"] }
    #expect(brain.asked == ["hi"])
    #expect(await tr.calls == 0)
}

@MainActor @Test func toggleHidesWhenVisible() async {
    let (c, _, _, _) = make(utterances: 0, transcripts: [], brain: FakeBrain(events: []))
    c.toggle()
    #expect(c.state == .listening)
    c.toggle()
    #expect(c.state == .hidden)
}

@MainActor @Test func toolEventsBecomeChips() async {
    let brain = FakeBrain(events: [.toolStarted(id: "1", name: "look"), .toolFinished(id: "1", name: "look", status: .ok), .text("A page.")])
    let (c, _, _, out) = make(utterances: 1, transcripts: ["what's this"], brain: brain)
    c.summon()
    await waitUntil { out.played == ["A page."] }
    #expect(c.chips == ["look ✓"])
}

@MainActor @Test func stopAfterFirstSentenceSilencesTheRest() async {
    let brain = FakeBrain(events: [.text("One. "), .text("Two. Three. Four. Five. ")])
    brain.gap = .milliseconds(150)
    let (c, mic, _, out) = make(utterances: 1, transcripts: ["count"], brain: brain, clip: .milliseconds(80))
    c.summon()
    await waitUntil { out.played.count >= 1 }
    await c.stopTalking()
    try? await Task.sleep(for: .milliseconds(600))
    #expect(out.played == ["One."])
    #expect(!mic.startedWhilePlaying)
}

@MainActor @Test func noiseIsIgnoredAndSheKeepsListening() async {
    let brain = FakeBrain(events: [.text("never")])
    let (c, mic, _, _) = make(utterances: 3, transcripts: ["Thank you.", "Thanks for watching!", "um"], brain: brain)
    c.summon()
    await waitUntil { mic.starts >= 4 }
    #expect(c.state == .listening)
    #expect(brain.asked.isEmpty)
}

@MainActor @Test func spokenYesAllows() async {
    let (c, _, _, out) = make(utterances: 1, transcripts: ["Yes please."], brain: FakeBrain(events: []))
    let answer = await c.ask("Send it to Priya?")
    #expect(answer == true)
    #expect(out.played == ["Send it to Priya?"])
}

@MainActor @Test func spokenNoRefuses() async {
    let (c, _, _, _) = make(utterances: 1, transcripts: ["no"], brain: FakeBrain(events: []))
    #expect(await c.ask("Delete it?") == false)
}

@MainActor @Test func silenceLeavesItToTheCard() async {
    let (c, _, _, _) = make(utterances: 0, transcripts: [], brain: FakeBrain(events: []))
    #expect(await c.ask("Delete it?") == nil)
}

@MainActor @Test func askGivesWayToListening() async {
    let (c, mic, _, _) = make(utterances: 0, transcripts: [], brain: FakeBrain(events: []))
    let asking = Task { await c.ask("Send?") }
    try? await Task.sleep(for: .milliseconds(30))
    c.summon()
    let start = Date()
    let answer = await asking.value
    #expect(answer == nil)
    #expect(Date().timeIntervalSince(start) < 0.3)
    #expect(c.state == .listening && mic.starts >= 2)
}

@MainActor @Test func herEarsReadyGoesOnWhenAudioArrivesAndOffWhenTheMicStops() async {
    let brain = FakeBrain(events: [.text("Hi.")])
    let (c, _, _, _) = make(utterances: 0, transcripts: [], brain: brain)
    #expect(!c.micReady)
    c.summon()
    await waitUntil { c.micReady }
    #expect(c.micReady && c.state == .listening)
    c.dismiss()
    #expect(!c.micReady)
}

@MainActor @Test func aVoiceThatIsNotTheOwnersGetsNoAnswerAndShesKeepsListening() async {
    let brain = FakeBrain(events: [.text("Should not be said.")])
    let (c, mic, tr, out) = make(utterances: 1, transcripts: ["what about you"], brain: brain)
    c.voiceGate = { _ in false }
    c.summon()
    await waitUntil { mic.starts >= 2 }
    try? await Task.sleep(for: .milliseconds(100))
    #expect(await tr.calls == 1)
    #expect(out.played.isEmpty)
    #expect(c.heard == "")
    #expect(c.state == .listening)
}

@MainActor @Test func theOwnersVoiceIsAnsweredAsBefore() async {
    let brain = FakeBrain(events: [.text("It's ten.")])
    let (c, _, _, out) = make(utterances: 1, transcripts: ["what's the time"], brain: brain)
    c.voiceGate = { _ in true }
    c.summon()
    await waitUntil { out.played.count == 1 }
    #expect(out.played == ["It's ten."])
}

// MARK: M1 and M2 (owner's OK, 2026-12-15)

@MainActor @Test func wordsThatStopMidThoughtWaitForTheRest() async {
    let brain = FakeBrain(events: [.text("Done.")])
    let (c, mic, tr, _) = make(utterances: 1, transcripts: ["Add a reminder saying that", "Add a reminder saying that buy milk"], brain: brain)
    c.moreTime = 0.5
    c.summon()
    await waitUntil { !brain.asked.isEmpty }
    // Nothing more was said: after the short wait she acts on what she has, once.
    #expect(brain.asked == ["Add a reminder saying that"])
    #expect(await tr.calls == 1)
    #expect(mic.starts >= 1)
}

@MainActor @Test func aFinishedRequestIsNotHeldBack() async {
    let brain = FakeBrain(events: [.text("Hi!")])
    let (c, _, _, out) = make(utterances: 1, transcripts: ["Open Notes."], brain: brain)
    c.moreTime = 30
    c.summon()
    await waitUntil(5) { out.played == ["Hi!"] }
    #expect(brain.asked == ["Open Notes."])
}

@MainActor @Test func threeOtherVoicesInARowAndSheRests() async {
    let (c, mic, _, _) = make(utterances: 5, transcripts: ["a", "b", "c", "d", "e"], brain: FakeBrain(events: []))
    c.voiceGate = { _ in false }
    c.restAfter = { 600 }
    c.summon()
    await waitUntil { c.state == .hidden }
    #expect(c.state == .hidden)
    #expect(mic.starts == 3)
}

@MainActor @Test func withNoWakeWordOtherVoicesDontCloseHerEars() async {
    let (c, mic, _, _) = make(utterances: 5, transcripts: ["a", "b", "c", "d", "e"], brain: FakeBrain(events: []))
    c.voiceGate = { _ in false }
    c.summon()
    await waitUntil { mic.starts >= 5 }
    #expect(c.state == .listening)
}

@MainActor @Test func nothingSaidForAWhileAndSheRests() async {
    let (c, _, _, _) = make(utterances: 0, transcripts: [], brain: FakeBrain(events: []))
    c.restAfter = { 0.3 }
    c.summon()
    await waitUntil { c.state == .hidden }
    #expect(c.state == .hidden)
}
