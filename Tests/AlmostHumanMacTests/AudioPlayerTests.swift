import Foundation
import Testing
@testable import AlmostHumanMac

/// A silent clip of the given length: real playback, nothing heard.
private func silence(_ seconds: Double) -> Data {
    let rate = 24000, bytes = Int(Double(rate) * seconds) * 2
    var d = Data()
    func le<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    d.append(contentsOf: Array("RIFF".utf8)); le(UInt32(36 + bytes)); d.append(contentsOf: Array("WAVEfmt ".utf8))
    le(UInt32(16)); le(UInt16(1)); le(UInt16(1)); le(UInt32(rate)); le(UInt32(rate * 2)); le(UInt16(2)); le(UInt16(16))
    d.append(contentsOf: Array("data".utf8)); le(UInt32(bytes)); d.append(Data(count: bytes))
    return d
}

// BUG-29: the give-up timer of an earlier clip must never stop a later one.
@Test @MainActor func aLongClipAfterAShortOneIsPlayedWhole() async throws {
    let player = AudioPlayer()
    for _ in 0..<3 {
        try await player.play(silence(0.3))
        let started = ContinuousClock.now
        try await player.play(silence(2.5))
        #expect(ContinuousClock.now - started > .seconds(2.3))
    }
}

// Talked over (M4.12): a paused clip keeps its place, and time spent paused doesn't use up its give-up time.
@Test @MainActor func aPausedClipWaitsAndThenPlaysTheRest() async throws {
    let player = AudioPlayer()
    let started = ContinuousClock.now
    let clip = Task { try await player.play(silence(1.0)) }
    try await Task.sleep(for: .milliseconds(300))
    await player.pause()
    try await Task.sleep(for: .milliseconds(2500))
    await player.resume()
    try await clip.value
    #expect(ContinuousClock.now - started > .seconds(3.3))
}

// …and one that arrives while she is paused doesn't start until she carries on.
@Test @MainActor func aClipThatArrivesWhilePausedWaits() async throws {
    let player = AudioPlayer()
    await player.pause()
    let started = ContinuousClock.now
    let clip = Task { try await player.play(silence(0.3)) }
    try await Task.sleep(for: .milliseconds(800))
    await player.resume()
    try await clip.value
    #expect(ContinuousClock.now - started > .milliseconds(1000))
}
