import Foundation

/// A take over the owner said yes to, for later. What is stored is what was read back, with their words.
public struct TimedHelper: Sendable, Equatable {
    public let id: Int64
    public let task: String
    public let apps: [String]
    public let words: String
    /// "18:00" when it repeats; empty for a single run.
    public let time: String
    /// "once", or the repeating days.
    public let days: String
    public let next: Date
}

extension MemoryStore {
    static let maxHelpers = 5, maxHelperRuns = 10
    public static let helperLateLimit: TimeInterval = 600

    /// Why it can't be saved, or nothing. Looked at before the owner is asked and again when saving.
    public func checkHelper(words: String) throws {
        if let why = MemoryFilter.refusal(words) { throw Refused.isPrivate(why) }
        guard try timedHelpers().count < Self.maxHelpers else { throw JobRefused.tooMany }
    }

    @discardableResult
    public func addHelper(task: String, apps: [String], words: String, time: String, days: String, next: Date) throws -> TimedHelper {
        try checkHelper(words: words)
        try db.run("INSERT INTO helpers(task, apps, words, time, days, next) VALUES (?, ?, ?, ?, ?, ?)",
                   [.text(task), .text(apps.joined(separator: "\n")), .text(words), .text(time), .text(days), .double(next.timeIntervalSince1970)])
        return try timedHelpers().max { $0.id < $1.id }!
    }

    public func timedHelpers() throws -> [TimedHelper] {
        try db.run("SELECT id, task, apps, words, time, days, next FROM helpers ORDER BY next").compactMap { r in
            guard let id = Int64(r[0]), let t = Double(r[6]) else { return nil }
            return TimedHelper(id: id, task: r[1], apps: r[2].components(separatedBy: "\n"), words: r[3], time: r[4], days: r[5], next: Date(timeIntervalSince1970: t))
        }
    }

    public func removeHelper(id: Int64) throws { try db.run("DELETE FROM helpers WHERE id = ?", [.int(id)]) }

    /// Removes this occurrence (or moves a repeating one on) before anything is done with it, so it never runs twice.
    @discardableResult
    public func passHelper(id: Int64, now: Date, calendar: Calendar) throws -> TimedHelper? {
        guard let h = try timedHelpers().first(where: { $0.id == id }) else { return nil }
        if h.days != "once", let next = JobTime.next(time: h.time, days: h.days, after: max(now, h.next), calendar: calendar) {
            try db.run("UPDATE helpers SET next = ? WHERE id = ?", [.double(next.timeIntervalSince1970), .int(id)])
        } else {
            try removeHelper(id: id)
        }
        return h
    }

    /// Takes one run from today's allowance; false when it is used up. Its own count, apart from jobs.
    public func countHelperRun(now: Date, calendar: Calendar) throws -> Bool {
        let day = "helper runs \(Int(calendar.startOfDay(for: now).timeIntervalSince1970))"
        let runs = Int(try db.run("SELECT value FROM settings WHERE key = ?", [.text(day)]).first?.first ?? "") ?? 0
        guard runs < Self.maxHelperRuns else { return false }
        try db.run("INSERT INTO settings(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value", [.text(day), .text(String(runs + 1))])
        return true
    }
}
