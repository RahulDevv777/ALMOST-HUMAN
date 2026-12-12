import Foundation

/// Decides when the owner has started and finished speaking, from the loudness of mic chunks.
public struct SilenceDetector: Sendable {
    public enum Event: Equatable, Sendable { case speechStarted, utteranceEnded, gaveUp }

    var threshold: Float
    private let endSilenceSamples: Int
    private let noSpeechSamples: Int
    private let maxUtteranceSamples: Int
    private let minSpeechSamples: Int
    private var total = 0, utterance = 0, quiet = 0, loudRun = 0
    private var started = false, done = false

    /// Judge speech against this listen's own room instead of one fixed loudness, so any mic volume, any voice and
    /// any room work without touching the input slider (owner, 2026-12-11; BUG-47).
    public let isAdaptive: Bool
    private let smoothSamples: Int
    private var heard: [(raw: Float, smooth: Float, n: Int)] = []
    /// The quietest quarter second of this listen. It only goes down, so a voice can never raise it (BUG-01 #7).
    private var room: Float?
    private var startAt = 0

    /// The room's loudness never counts as lower than this (a mic that sends exact zeros).
    static let roomFloor: Float = 0.0003
    /// Speech must stand this many times above the room; the room's own ups and downs stay under it.
    static let aboveRoom: Float = 2.5
    /// Even in a dead-quiet room, speech is at least this loud (fans, breath and clicks stay under it).
    static let leastSpeech: Float = 0.003
    /// Back under this share of the speech line counts as quiet again.
    static let quietShare: Float = 0.8
    /// In a room with talk or a TV, quiet is anything up to this many times its usual level.
    static let aboveUsualRoom: Float = 2.0
    /// …but never above this share of the owner's own voice, so their softer words are not taken for quiet.
    static let ownVoiceShare: Float = 0.5

    public init(sampleRate: Double = 16_000, threshold: Float = 0.012, endSilence: TimeInterval = 1.0,
                maxNoSpeech: TimeInterval = 8, maxUtterance: TimeInterval = 30, minSpeech: TimeInterval = 0.25, adaptive: Bool = false) {
        isAdaptive = adaptive
        smoothSamples = Int(0.25 * sampleRate)
        minSpeechSamples = Int(minSpeech * sampleRate)
        self.threshold = threshold
        endSilenceSamples = Int(endSilence * sampleRate)
        noSpeechSamples = Int(maxNoSpeech * sampleRate)
        maxUtteranceSamples = Int(maxUtterance * sampleRate)
    }

    public mutating func feed(_ chunk: [Float]) -> Event? {
        guard !done, !chunk.isEmpty else { return nil }
        let n = chunk.count
        total += n
        if isAdaptive { return feedAdaptive(chunk) }
        let loud = Self.rms(chunk) > threshold
        if !started {
            if loud {
                loudRun += n
                // A cough or a click is too short to count as speech.
                if loudRun >= minSpeechSamples { started = true; utterance = loudRun; quiet = 0; return .speechStarted }
            } else {
                loudRun = 0
            }
            if total >= noSpeechSamples { done = true; return .gaveUp }
            return nil
        }
        utterance += n
        quiet = loud ? 0 : quiet + n
        if quiet >= endSilenceSamples || utterance >= maxUtteranceSamples { done = true; return .utteranceEnded }
        return nil
    }

    /// Speech is what stands well above the quietest stretch heard so far. Everything heard is judged again whenever
    /// the room turns out quieter, so words spoken the moment she wakes, before any quiet, still count.
    /// The end is judged on quarter-second averages, so one click or a word from across the room doesn't reset it:
    /// back down to about twice the room's usual level, never asking for less than half of the owner's own voice.
    private mutating func feedAdaptive(_ chunk: [Float]) -> Event? {
        let raw = Self.rms(chunk)
        var sum = raw * Float(chunk.count), span = chunk.count
        for c in heard.reversed() {
            if span >= smoothSamples { break }
            sum += c.raw * Float(c.n); span += c.n
        }
        let smooth = sum / Float(span)
        heard.append((raw, smooth, chunk.count))
        if span >= smoothSamples { room = min(room ?? .infinity, smooth) }
        let floor = max(room ?? .infinity, Self.roomFloor)
        let speech = max(Self.aboveRoom * floor, Self.leastSpeech)
        if !started {
            var run = 0, before = 0
            for c in heard {
                before += c.n
                run = c.raw > speech ? run + c.n : 0
                if run >= minSpeechSamples {
                    started = true
                    startAt = before - run
                    return .speechStarted
                }
            }
            if total >= noSpeechSamples { done = true; return .gaveUp }
            return nil
        }
        var quietLine = Self.quietShare * speech
        let roomLevels = heard.map(\.smooth).filter { $0 <= speech }
        if let usual = Self.median(roomLevels) { quietLine = max(quietLine, Self.aboveUsualRoom * usual) }
        var at = 0
        let voice = heard.compactMap { c -> Float? in defer { at += c.n }; return at >= startAt && c.raw > speech ? c.raw : nil }
        if let own = Self.median(voice) { quietLine = min(quietLine, max(Self.quietShare * speech, Self.ownVoiceShare * own)) }
        var still = 0
        for c in heard.reversed() {
            if c.smooth > quietLine { break }
            still += c.n
        }
        if still >= endSilenceSamples || total - startAt >= maxUtteranceSamples { done = true; return .utteranceEnded }
        return nil
    }

    static func median(_ v: [Float]) -> Float? { v.isEmpty ? nil : v.sorted()[v.count / 2] }

    /// The last chunk's loudness, 0…1, for the orb.
    public static func rms(_ chunk: [Float]) -> Float {
        guard !chunk.isEmpty else { return 0 }
        var sum: Float = 0
        for s in chunk { sum += s * s }
        return (sum / Float(chunk.count)).squareRoot()
    }
}
