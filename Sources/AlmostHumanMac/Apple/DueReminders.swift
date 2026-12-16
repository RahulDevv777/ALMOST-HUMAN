import Foundation

/// A reminder with a time is said aloud when it comes due, the way a person beside you would: "Remind me at 4:15 to drink
/// water" was only added to Reminders, and at 4:15 she said nothing (owner, 2026-12-16). Each one is said once, also
/// when it was moved to a later time and comes due again.
public enum DueReminders {
    /// How late a reminder may still be said: the Mac was asleep, or she was busy.
    public static let window: TimeInterval = 15 * 60

    /// Which reminders to say now, with the words to say. `told` holds the keys already said.
    public static func due(_ items: [ReminderInfo], now: Date, told: Set<String>) -> [(key: String, line: String)] {
        items.compactMap { r in
            guard !r.done, r.timed, let due = r.due, due <= now, now.timeIntervalSince(due) < window else { return nil }
            let key = key(r.id, due)
            guard !told.contains(key) else { return nil }
            return (key, line(r.title, due: due, now: now))
        }
    }

    public static func key(_ id: String, _ due: Date) -> String { "\(id)@\(Int(due.timeIntervalSince1970))" }

    /// "It's 4:15. You asked me to remind you: drink water." Late ones say when they were for.
    public static func line(_ title: String, due: Date, now: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = Calendar.current.component(.minute, from: due) == 0 ? "h a" : "h:mm"
        let at = f.string(from: due).replacingOccurrences(of: "AM", with: "a.m.").replacingOccurrences(of: "PM", with: "p.m.")
        let what = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let thing = what.isEmpty ? "" : ": \(what.prefix(1).lowercased() + what.dropFirst())"
        return now.timeIntervalSince(due) < 120
            ? "It's \(at). You asked me to remind you\(thing)."
            : "A reminder from \(at)\(thing)."
    }

    /// Keys kept for two days; older ones can't come due again inside the window.
    public static func pruned(_ told: Set<String>, now: Date) -> Set<String> {
        told.filter { k in
            guard let t = k.split(separator: "@").last.flatMap({ Double($0) }) else { return false }
            return now.timeIntervalSince1970 - t < 2 * 86_400
        }
    }
}
