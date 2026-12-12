import Foundation

/// When each part of an Ink drawing draws itself on: one after another, a little overlapped, the whole quickly.
public struct InkTiming: Sendable, Equatable {
    public let parts: Int
    public let duration: TimeInterval
    let slot: TimeInterval
    let step: TimeInterval

    public init(parts: Int, total: TimeInterval? = nil, overlap: Double = 0.35) {
        let n = max(1, parts)
        self.parts = n
        let total = total ?? Self.pace(n)
        duration = total
        slot = total / (1 + Double(n - 1) * (1 - overlap))
        step = slot * (1 - overlap)
    }

    /// How long a drawing of `parts` parts takes: brisk, and never more than 2.4 s however big.
    public static func pace(_ parts: Int) -> TimeInterval { min(2.4, 0.5 + 0.18 * Double(max(1, parts))) }

    /// How far part `part` has drawn at time `t` after the start, 0 to 1.
    public func progress(_ part: Int, at t: TimeInterval) -> Double {
        let start = Double(min(max(0, part), parts - 1)) * step
        guard slot > 0 else { return 1 }
        return min(1, max(0, (t - start) / slot))
    }
}
