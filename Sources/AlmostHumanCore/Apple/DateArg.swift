import Foundation

/// Dates from the model, parsed in code. Only ISO 8601 is accepted ("2026-12-03T15:00", optional seconds
/// and offset; a bare date is the start of that day), read in the owner's time zone unless an offset is given.
public enum DateArg {
    public static let hint = "Give the date as 2026-12-03T15:00 (or 2026-12-03 for a whole day)."

    public static func parse(_ s: String, timeZone: TimeZone) -> Date? {
        let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "T")
        let re = try! NSRegularExpression(pattern: #"^(\d{4})-(\d{2})-(\d{2})(?:T(\d{2}):(\d{2})(?::(\d{2}))?(?:\.\d+)?(Z|[+-]\d{2}:?\d{2})?)?$"#)
        guard let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { return nil }
        func g(_ i: Int) -> String? { Range(m.range(at: i), in: t).map { String(t[$0]) } }
        var c = DateComponents()
        c.year = Int(g(1)!); c.month = Int(g(2)!); c.day = Int(g(3)!)
        c.hour = g(4).flatMap(Int.init) ?? 0; c.minute = g(5).flatMap(Int.init) ?? 0; c.second = g(6).flatMap(Int.init) ?? 0
        var zone = timeZone
        if let z = g(7) {
            if z == "Z" { zone = TimeZone(secondsFromGMT: 0)! } else {
                let digits = z.dropFirst().replacingOccurrences(of: ":", with: "")
                guard let h = Int(digits.prefix(2)), let mm = Int(digits.suffix(2)) else { return nil }
                zone = TimeZone(secondsFromGMT: (z.hasPrefix("-") ? -1 : 1) * (h * 3600 + mm * 60))!
            }
        }
        guard (1...12).contains(c.month!), (1...31).contains(c.day!), (0...23).contains(c.hour!), (0...59).contains(c.minute!), (0...59).contains(c.second!) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        guard let d = cal.date(from: c), cal.component(.day, from: d) == c.day else { return nil }
        return d
    }

    /// "Thu 3 Dec, 15:00" in the owner's zone.
    public static func show(_ d: Date, timeZone: TimeZone, allDay: Bool = false) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB"); f.timeZone = timeZone
        f.dateFormat = allDay ? "EEE d MMM" : "EEE d MMM, HH:mm"
        return f.string(from: d)
    }
}
