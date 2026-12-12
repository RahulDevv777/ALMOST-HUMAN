import Foundation

/// A check that didn't work, for any watch and any reason (page too big, blocked, slow brain, mail not readable):
/// try another way soon, then the owner's Safari for a page, then tell them once, and keep trying quietly after that.
public enum WatchTrouble {
    public enum Step: Sendable, Equatable { case retrySoon, moveToSafari, tellOnce, keepTrying }
    /// How soon a failed check is tried again, another way.
    public static let soon: TimeInterval = 30

    public static func next(fails: Int, kind: WatchKind) -> Step {
        switch fails {
        case ...1: return .retrySoon
        case 2: return kind == .web ? .moveToSafari : .retrySoon
        case 3: return .tellOnce
        default: return .keepTrying
        }
    }
}

extension MemoryStore {
    /// One more failed check in a row; it is looked at again soon. Returns how many in a row.
    public func checkFailed(_ id: Int64, now: Date) throws -> Int {
        try db.run("UPDATE watches SET fails = fails + 1, next = ? WHERE id = ?", [.double(now.addingTimeInterval(WatchTrouble.soon).timeIntervalSince1970), .int(id)])
        return try watches().first { $0.id == id }?.fails ?? 0
    }

    public func checkWorked(_ id: Int64) throws { try db.run("UPDATE watches SET fails = 0 WHERE id = ?", [.int(id)]) }

    /// "Keep going?" was just asked (on a call or the Mac): not again for ten minutes.
    public func askedNow(_ id: Int64, at: Date) throws {
        try db.run("UPDATE watches SET lastask = ? WHERE id = ?", [.double(at.timeIntervalSince1970), .int(id)])
    }
}
