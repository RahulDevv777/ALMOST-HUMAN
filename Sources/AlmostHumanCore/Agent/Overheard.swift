import Foundation

/// The microphone is in a room: a TV, a video or other people can be heard too. When what was heard isn't meant for
/// her, the model answers only `marker`, and nothing of that reply is said or shown.
public final class Overheard: @unchecked Sendable {
    public static let marker = "[not for me]"
    public static let rule = "- Your microphone is in a room where a TV, videos, ads or other people may be heard. If what you heard doesn't make sense as something said to you (a stray fragment, an ad, a line from a video, someone else's conversation), don't use any tool and reply with exactly \(marker) and nothing else. When it could be for you, answer it as usual."

    /// What the speech-to-text model writes when it hears noise, a TV or a video, not a person talking to her. Dropped
    /// before any brain sees it (owner's log, 2026-12-15: "- Loud.", "- Round. - Round.", "Sunday. He is a Sunday.
    /// He is a Sunday." were each taken as requests).
    public static func isNoise(_ heard: String) -> Bool {
        let t = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return true }
        // Subtitle-style dialogue dashes: the ears were trained on film subtitles, and write them for TV talk and noise.
        if t.hasPrefix("- ") || t.hasPrefix("– ") || t.hasPrefix("— ") || t.hasPrefix("-") && t.dropFirst().first?.isUppercase == true { return true }
        let lower = t.lowercased()
        let stock = ["thanks for watching", "thank you for watching", "please subscribe", "like and subscribe", "subtitles by",
                     "amara.org", "transcribed by", "see you in the next video", "don't forget to subscribe"]
        if stock.contains(where: lower.contains) { return true }
        // The same sentence over and over is the ears looping on a sound, not someone talking.
        let sentences = lower.split(whereSeparator: { ".!?".contains($0) })
            .map { $0.filter { $0.isLetter || $0 == " " }.split(separator: " ").joined(separator: " ") }.filter { !$0.isEmpty }
        // Three sentences at least: someone may well say "Go back. Go back." on purpose.
        if sentences.count >= 3 {
            var repeats = 0
            for (a, b) in zip(sentences, sentences.dropFirst()) where a == b && a.contains(" ") { repeats += 1 }
            if repeats >= 1 { return true }
        }
        return false
    }

    private let lock = NSLock()
    private let forward: @Sendable (TurnEvent) -> Void
    private var held = ""
    private var decided = false
    public private(set) var swallowed = false

    public init(_ forward: @escaping @Sendable (TurnEvent) -> Void) { self.forward = forward }

    /// Holds the start of the reply until it is clear whether it is the marker.
    public func pass(_ e: TurnEvent) {
        guard case .text(let t) = e else { return forward(e) }
        let flush: String? = lock.withLock {
            // The marker is never said, even after other words.
            if decided { return swallowed ? nil : t.replacingOccurrences(of: Self.marker, with: "") }
            held += t
            let start = held.trimmingCharacters(in: .whitespacesAndNewlines)
            if start.isEmpty { return nil }
            if Self.marker.hasPrefix(start) { return nil }
            decided = true
            if start.hasPrefix(Self.marker) { swallowed = true; return nil }
            defer { held = "" }
            return held
        }
        if let flush { forward(.text(flush)) }
    }

    /// The reply is over: anything held that turned out not to be the marker is passed on.
    public func finish() {
        let flush: String? = lock.withLock {
            guard !decided else { return nil }
            decided = true
            let start = held.trimmingCharacters(in: .whitespacesAndNewlines)
            if start == Self.marker || start.isEmpty { swallowed = !start.isEmpty; return nil }
            return held
        }
        if let flush { forward(.text(flush)) }
    }

    public static func isMarker(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(marker) }
}
