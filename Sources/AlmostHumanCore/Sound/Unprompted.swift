import Foundation

/// When she may say something nobody asked for (the evening reminder, a finished job).
public enum Unprompted {
    /// How long she stays quiet after the owner puts her away.
    public static let quietAfterClose: TimeInterval = 60

    /// Not right after the owner closed her: they just told her to stop (owner, 2026-12-11).
    public static func mayTalk(closedAt: Date?, now: Date = Date()) -> Bool {
        guard let closedAt else { return true }
        return now.timeIntervalSince(closedAt) >= quietAfterClose
    }
}
