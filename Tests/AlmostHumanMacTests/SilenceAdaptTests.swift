import Foundation
import Testing
@testable import AlmostHumanMac

// One mic chunk is about 85 ms (4096 samples at 48 kHz, made 16 kHz). Loudness is the chunk's RMS.
private let n = 1365
private func secs(_ s: Double) -> Int { Int((s * 16_000 / Double(n)).rounded()) }
private func chunk(_ rms: Float, _ i: Int) -> [Float] {
    (0..<n).map { Float(sin(Double($0 + i * n) * 0.3)) * rms * 1.4142 }
}
/// A room that wobbles between `lo` and `hi`, never still.
private func room(_ lo: Float, _ hi: Float, _ count: Int, from start: Int = 0) -> [[Float]] {
    (0..<count).map { k in let i = start + k; let w = Float(0.5 + 0.5 * sin(Double(i) * 1.7) * cos(Double(i) * 0.37)); return chunk(lo + (hi - lo) * w, i) }
}
/// Speech: syllables and short gaps between `lo` and `hi`.
private func voice(_ lo: Float, _ hi: Float, _ count: Int, from start: Int = 0) -> [[Float]] {
    (0..<count).map { k in let i = start + k; let w = Float(abs(sin(Double(i) * 0.9))); return chunk(lo + (hi - lo) * w, i) }
}
private func adaptive() -> SilenceDetector { SilenceDetector(endSilence: 1.1, maxNoSpeech: 8, adaptive: true) }

/// Feeds chunks; returns each event with the chunk index it came on.
private func run(_ d: inout SilenceDetector, _ chunks: [[Float]]) -> [(SilenceDetector.Event, Int)] {
    var out: [(SilenceDetector.Event, Int)] = []
    for (i, c) in chunks.enumerated() { if let e = d.feed(c) { out.append((e, i)) } }
    return out
}

@Test func aLoudMicInANoisyRoomStillHearsTheEnd() {
    // The owner's Mac at input volume 50: the room alone read 0.0126…0.031 (BUG-47). It used to wait the full 30 s.
    var d = adaptive()
    let r1 = room(0.0126, 0.031, secs(1)), v = voice(0.05, 0.2, secs(2), from: r1.count), r2 = room(0.0126, 0.031, secs(10), from: r1.count + v.count)
    let ev = run(&d, r1 + v + r2)
    #expect(ev.map(\.0) == [.speechStarted, .utteranceEnded])
    let afterSpeech = Double((ev.last?.1 ?? 0) - (r1.count + v.count)) * Double(n) / 16_000
    #expect(afterSpeech >= 1.0 && afterSpeech <= 1.8, "ended \(afterSpeech) s after speaking")
}

@Test func aNoisyRoomAloneIsNotSpeech() {
    var d = adaptive()
    #expect(run(&d, room(0.0126, 0.031, secs(9))).map(\.0) == [.gaveUp])
}

@Test func aSoftVoiceOnAQuietMicIsHeard() {
    // Input volume turned low: the room near 0.001, a soft voice only 0.004…0.009, under the old fixed 0.012.
    var d = adaptive()
    let r1 = room(0.0008, 0.0014, secs(1)), v = voice(0.004, 0.009, secs(2), from: r1.count), r2 = room(0.0008, 0.0014, secs(3), from: r1.count + v.count)
    #expect(run(&d, r1 + v + r2).map(\.0) == [.speechStarted, .utteranceEnded])
}

@Test func aLoudVoiceInAQuietRoomEndsQuickly() {
    var d = adaptive()
    let r1 = room(0.002, 0.004, secs(1)), v = voice(0.08, 0.4, secs(2), from: r1.count), r2 = room(0.002, 0.004, secs(4), from: r1.count + v.count)
    let ev = run(&d, r1 + v + r2)
    #expect(ev.map(\.0) == [.speechStarted, .utteranceEnded])
    let afterSpeech = Double((ev.last?.1 ?? 0) - (r1.count + v.count)) * Double(n) / 16_000
    #expect(afterSpeech <= 1.5)
}

@Test func speakingTheMomentSheWakesStillCounts() {
    // No quiet before the first word (BUG-01 #7): the words are judged again once the room is known.
    var d = adaptive()
    let v = voice(0.03, 0.15, secs(3)), r = room(0.003, 0.006, secs(3), from: v.count)
    #expect(run(&d, v + r).map(\.0) == [.speechStarted, .utteranceEnded])
}

@Test func aLongSentenceWithoutPausesIsNotCutOff() {
    // 12 s of talking without a breath: she must not give up at 8 s.
    var d = adaptive()
    let r1 = room(0.003, 0.005, secs(0.5)), v = voice(0.04, 0.12, secs(12), from: r1.count), r2 = room(0.003, 0.005, secs(3), from: r1.count + v.count)
    let ev = run(&d, r1 + v + r2)
    #expect(ev.map(\.0) == [.speechStarted, .utteranceEnded])
    #expect((ev.last?.1 ?? 0) >= r1.count + v.count)
}

@Test func aShortPauseMidSentenceDoesNotEndIt() {
    var d = adaptive()
    let r1 = room(0.003, 0.005, secs(1)), a = voice(0.05, 0.15, secs(1.5), from: r1.count)
    let gap = room(0.003, 0.005, secs(0.6), from: r1.count + a.count)
    let b = voice(0.05, 0.15, secs(1.5), from: r1.count + a.count + gap.count)
    let ev = run(&d, r1 + a + gap + b)
    #expect(ev.map(\.0) == [.speechStarted])
}

@Test func aCoughIsNotSpeechEitherWay() {
    var d = adaptive()
    let r1 = room(0.003, 0.005, secs(1)), cough = voice(0.2, 0.3, 1, from: r1.count), r2 = room(0.003, 0.005, secs(8), from: r1.count + 1)
    #expect(!run(&d, r1 + cough + r2).map(\.0).contains(.speechStarted))
}

@Test func talkingThroughTheWholeListenEndsAtTheLimit() {
    var d = SilenceDetector(endSilence: 1.1, maxNoSpeech: 8, maxUtterance: 5, adaptive: true)
    let ev = run(&d, room(0.003, 0.005, secs(0.5)) + voice(0.05, 0.15, secs(7), from: secs(0.5)))
    #expect(ev.map(\.0) == [.speechStarted, .utteranceEnded])
}

@Test func digitalSilenceThenSpeechWorks() {
    // A mic that sends exact zeros before the voice (some USB mics): no division by nothing, speech still found.
    var d = adaptive()
    let z = Array(repeating: [Float](repeating: 0, count: n), count: secs(1))
    let ev = run(&d, z + voice(0.02, 0.08, secs(2), from: z.count) + z + z)
    #expect(ev.map(\.0) == [.speechStarted, .utteranceEnded])
}

@Test func herUsualListenerFollowsTheRoom() {
    #expect(TurnCoordinator.defaultDetector(idleTimeout: 8).isAdaptive)
}

@Test func clicksAndChatterAfterYouStopDoNotHoldHer() {
    // A room with talk or a TV: short bursts up to three times its usual level after the owner stops (seen at
    // input volume 29 on 2026-12-11). She still ends about a second after the owner's last word.
    var d = adaptive()
    let r1 = room(0.009, 0.03, secs(1))
    let v = voice(0.08, 0.25, secs(2.5), from: r1.count)
    var after = room(0.009, 0.03, secs(6), from: r1.count + v.count)
    for k in stride(from: 3, to: after.count, by: 7) { after[k] = chunk(0.07, k) }
    let ev = run(&d, r1 + v + after)
    #expect(ev.map(\.0) == [.speechStarted, .utteranceEnded])
    let afterSpeech = Double((ev.last?.1 ?? 0) - (r1.count + v.count)) * Double(n) / 16_000
    #expect(afterSpeech <= 2.0, "ended \(afterSpeech) s after speaking")
}

@Test func herUsualListenerStopsAfterTwentySecondsOfTalk() {
    // Owner, 2026-12-11: never wait 30 s in a noisy room; 20 s still fits a long request.
    var d = TurnCoordinator.defaultDetector(idleTimeout: 8)
    let ev = run(&d, room(0.003, 0.005, secs(0.5)) + voice(0.05, 0.15, secs(26), from: secs(0.5)))
    #expect(ev.map(\.0) == [.speechStarted, .utteranceEnded])
    let at = Double((ev.last?.1 ?? 0) + 1) * Double(n) / 16_000
    #expect(at >= 20 && at <= 21.5, "ended at \(at) s")
}
