import Foundation

/// Spots the owner starting to talk while Almost Human is talking. The bar sits above both what is left of her voice and
/// the room's own steady noise, which differs a lot from hour to hour (BUG-46).
struct CutInDetector {
    private var detector = SilenceDetector(threshold: 0.025, endSilence: 1.0, maxNoSpeech: 100_000, maxUtterance: 15, minSpeech: 0.3)
    /// Loudness of the last few seconds before anyone spoke.
    private var recent: [Float] = []
    private var started = false
    /// Raised each time a pause turns out to be for nothing.
    private let strictness: Float

    init(strictness: Float = 1) { self.strictness = strictness }

    mutating func feed(_ chunk: [Float]) -> SilenceDetector.Event? {
        guard !chunk.isEmpty else { return nil }
        if !started {
            recent.append(SilenceDetector.rms(chunk))
            if recent.count > 50 { recent.removeFirst() }
            // The newest ones may be the first word itself, so the room is judged by those before them.
            let room = recent.dropLast(3).sorted()
            detector.threshold = max(0.025, room.isEmpty ? 0 : 2 * room[room.count / 2]) * strictness
        }
        let event = detector.feed(chunk)
        if event == .speechStarted { started = true }
        return event
    }
}
