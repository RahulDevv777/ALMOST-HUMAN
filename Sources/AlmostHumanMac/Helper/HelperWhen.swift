import Foundation
import AlmostHumanCore

/// The "when" of a take over, read by code from the owner's words.
struct HelperWhen: Equatable {
    var minutes: Int?
    var hour: Int?
    var minute = 0
    /// nil: not said, so whichever of morning or evening is meant is worked out.
    var pm: Bool?
    var tomorrow = false
    /// "once", or the repeating days.
    var days = "once"

    private static let counts = ["a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
                                 "ten": 10, "eleven": 11, "twelve": 12, "fifteen": 15, "twenty": 20, "thirty": 30, "forty five": 45, "forty-five": 45, "forty": 40, "sixty": 60]
    private static let number = #"(\d{1,4}|half an|forty[ -]five|a|an|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|fifteen|twenty|thirty|forty|sixty)"#
    private static let hourWord = #"(\d{1,2}(?:[:.]\d{2})?|noon|midnight|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)"#
    private static let dayName = #"(?:mon|tues|wednes|thurs|fri|satur|sun)days?"#
    private static let dayWords = #"(?:every ?day|daily|every weekday|every weekend|(?:on )?weekdays|(?:on )?weekends|(?:every|on) "# + dayName + #"(?: and "# + dayName + #")*|tomorrow|today|tonight)"#
    private static let part = #"(?: (?:in the (?:morning|afternoon|evening)|at night))"#

    static let relative = #"(?:in|after) "# + number + #" ?(?:minutes?|mins?|hours?)(?: from now)?"#
    static let clock = "(?:" + dayWords + #",? )?(?:at) "# + hourWord + #"(?: ?(?:a\.m\.?|p\.m\.?|am\b|pm\b))?(?: o'clock)?(?: sharp)?(?:"# + part + ")?(?:,? " + dayWords + ")?" + part + "?"
    /// Either, as one phrase.
    static let phrase = "(?:\\b" + relative + "\\b|\\b" + clock + "(?![\\w:]))"

    init?(_ text: String) {
        let t = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
        if t.hasPrefix("in ") || t.hasPrefix("after ") {
            guard let m = t.firstMatch(of: try! Regex(Self.number + #" ?(minutes?|mins?|hours?)"#)),
                  let said = m.output[1].substring.map(String.init), let unit = m.output[2].substring else { return nil }
            let hours = unit.hasPrefix("hour")
            let total: Int
            if said == "half an" { guard hours else { return nil }; total = 30 }
            else { guard let n = Int(said) ?? Self.counts[said] else { return nil }; total = hours ? n * 60 : n }
            guard (1...1440).contains(total) else { return nil }
            minutes = total
            return
        }
        guard let m = t.firstMatch(of: try! Regex(#"\bat "# + Self.hourWord)), let said = m.output[1].substring.map(String.init) else { return nil }
        if said == "noon" { hour = 12; pm = true }
        else if said == "midnight" { hour = 0; pm = false }
        else {
            let bits = said.split(whereSeparator: { $0 == ":" || $0 == "." })
            guard let h = Int(bits[0]) ?? Self.counts[String(bits[0])], (0...23).contains(h) else { return nil }
            hour = h
            minute = bits.count > 1 ? Int(bits[1]) ?? 60 : 0
            guard minute < 60 else { return nil }
        }
        func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
        if pm == nil {
            if has(#"\d ?p\.?m|\bpm\b|in the (afternoon|evening)|tonight|at night"#) { pm = true }
            else if has(#"\d ?a\.?m|\bam\b|in the morning"#) { pm = false }
        }
        tomorrow = has(#"\btomorrow\b"#)
        if has(#"every ?day|daily"#) { days = "daily" }
        else if has("weekday") { days = "weekdays" }
        else if has("weekend") { days = "weekends" }
        else {
            let named = ["mon", "tues", "wednes", "thurs", "fri", "satur", "sun"].filter { has("\\b\($0)day") }.map { String($0.prefix(3)) }
            if !named.isEmpty {
                if has(#"\bevery\b"#) || has(#"days\b"#) { days = named.joined(separator: ",") }
                else { oneDay = named[0] }
            }
        }
    }

    /// "on Friday", once.
    var oneDay: String?

    /// The first time it would run, with the 24-hour time that was settled on.
    func next(after now: Date, calendar: Calendar) -> (date: Date, time: String)? {
        if let minutes { return (now.addingTimeInterval(Double(minutes) * 60), "") }
        guard let hour else { return nil }
        let hours: [Int]
        if hour > 12 || hour == 0 { hours = [hour] }
        else if let pm { hours = [hour % 12 + (pm ? 12 : 0)] }
        // Neither said: whichever comes first today; for another day, 7 to 11 is morning and the rest afternoon.
        else if days != "once" || tomorrow || oneDay != nil { hours = [(7...11).contains(hour) ? hour : hour % 12 + 12] }
        else { hours = [hour % 12, hour % 12 + 12] }
        let from = tomorrow ? calendar.startOfDay(for: now.addingTimeInterval(86400)).addingTimeInterval(-1) : now
        return hours.compactMap { h -> (Date, String)? in
            let time = String(format: "%02d:%02d", h, minute)
            return JobTime.next(time: time, days: oneDay ?? (days == "once" ? "once" : days), after: from, calendar: calendar).map { ($0, time) }
        }.min { $0.0 < $1.0 }
    }
}
