import Foundation

/// The microphone is in a room: a TV, a video or other people can be heard too. When what was heard isn't meant for
/// her, the model answers only `marker`, and nothing of that reply is said or shown.
public final class Overheard: @unchecked Sendable {
    public static let marker = "[not for me]"
    public static let rule = "- Your microphone is in a room where a TV, videos, ads or other people may be heard. If what you heard doesn't make sense as something said to you (a stray fragment, an ad, a line from a video, someone else's conversation), don't use any tool and reply with exactly \(marker) and nothing else. When it could be for you, answer it as usual."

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
            if decided { return swallowed ? nil : t }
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
