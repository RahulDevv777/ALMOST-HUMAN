import Foundation

/// When each step of a drawing draws, paced to her voice: a step lasts about as long as its words take to say,
/// and draws in the first part of that time, so the picture is there as she talks about it.
public struct SketchPacing: Sendable, Equatable {
    public let starts: [TimeInterval]
    public let draws: [TimeInterval]
    public let total: TimeInterval
    /// Her speaking speed, words a second.
    public static let wordsPerSecond = 2.6
    /// The frame and title come first, while she starts talking.
    public static let lead: TimeInterval = 0.9

    public init(says: [String]) {
        var t = Self.lead, starts: [TimeInterval] = [], draws: [TimeInterval] = []
        for say in says {
            let words = Double(say.split(whereSeparator: \.isWhitespace).count)
            let slot = words == 0 ? 1.3 : min(10, max(1.6, words / Self.wordsPerSecond))
            starts.append(t)
            draws.append(min(1.4, slot * 0.7))
            t += slot
        }
        self.starts = starts
        self.draws = draws
        total = t
    }

    /// How far step `i` has drawn at `t`, 0 to 1.
    public func progress(_ i: Int, at t: TimeInterval) -> Double {
        guard starts.indices.contains(i) else { return t > 0 ? 1 : 0 }
        return min(1, max(0, (t - starts[i]) / draws[i]))
    }

    /// The step she is talking about at `t`, or nil before the first and once all are done.
    public func speaking(at t: TimeInterval) -> Int? {
        guard t >= Self.lead, t < total else { return nil }
        return starts.lastIndex { $0 <= t }
    }
}
