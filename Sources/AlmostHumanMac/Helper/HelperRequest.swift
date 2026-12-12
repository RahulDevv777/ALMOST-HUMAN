import Foundation
import AlmostHumanCore

/// What the owner's words ask of the helper, decided in code before any model sees them.
public enum HelperRequest: Equatable, Sendable {
    case now(HelperPlan)
    case at(HelperPlan, Timing)
    case list
    case cancel(String)
    /// Something to say instead.
    case say(String)

    public struct Timing: Equatable, Sendable {
        public let date: Date
        /// "18:00"; empty for "in 3 minutes".
        public let time: String
        public let days: String
        public let minutes: Int?
    }

    static let example = "To set a time, say it first, like this: at 6 PM, take over and, in Safari, and then the task."
    private static var talk: String { #"^\W*(?:(?:hey|hi|ok|okay|so|now|\#(Called.regex)|please|(?:can|could|will|would)\W+you)\W+)*"# }

    private static let count = #"(?:\d{1,4}(?:[:.]\d{2})?|an?|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|fifteen|twenty|thirty|forty|sixty|a few|a couple of|half an)"#
    private static let timedWords = [
        #"\b"# + count + #" ?(?:a\.m\.?|p\.m\.?|pm\b|o'clock|minutes?\b|mins?\b|hours?\b)"#,
        #"\b(?:half past|quarter (?:past|to))\b"#,
        #"\b(?:at|by|around|about|after|before|until)\s+(?:(?:about|around)\s+)?(?:\d|(?:one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)\b)"#,
        #"\b(?:tonight|tomorrow|later|noon|midnight|daily|weekdays|weekends|every ?(?:day|morning|afternoon|evening|night|week|weekday|weekend))\b"#,
        #"\b(?:on|every|next)\s+(?:mon|tues|wednes|thurs|fri|satur|sun)days?\b|\bnext week\b"#,
    ]

    /// Anything that may mean "not now". Only ever used to hold back, so it is deliberately wide.
    static func soundsTimed(_ words: String) -> Bool {
        TimeWords.present(words) || timedWords.contains { words.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
    }

    static let notSure = "I didn't start a take over, and I haven't done anything. If you want one, say: take over, and then the task, naming the app. Otherwise, ask without the words take over."
    static let refused = "Okay, I won't."
    /// Requests that only talk about taking over: a message, a note, a reminder, a question, a search.
    private static let outward = #"(?:send|message|text|whatsapp|email|mail|reply|tell|remind|remember|note|make a (?:note|reminder)|set a reminder|search|look up|google)\b"#
    /// These are about something else only when no app is named: "how about you take over in Safari" is not.
    private static let asking = #"(?:add|find out|read|who|what|why(?! don)|how(?! about)|when(?! you)|where|is|are|did|does|do i|do you know)\b"#

    /// nil: nothing to do with the helper.
    public static func read(_ words: String, installed: [String], now: Date, calendar: Calendar) -> HelperRequest? {
        func has(_ s: String, _ p: String) -> Bool { s.range(of: p, options: [.regularExpression, .caseInsensitive]) != nil }
        if has(words, talk + #"(?:cancel|delete|remove)\b.{0,60}\btake[\s-]?overs?\b"#) { return .cancel(words) }
        if has(words, talk + #"(?:(?:list|show|read)\b.{0,30}\btake[\s-]?overs\b|(?:what|which|any|do i have)\b.{0,30}\btake[\s-]?overs?\b.{0,20}\b(?:set|scheduled|waiting|planned|do i have)\b|(?:what|which)\b.{0,10}\b(?:scheduled|waiting) take[\s-]?overs\b)"#) { return .list }
        guard HelperPlan.mentions(words) else { return nil }
        let question = has(words, talk + asking) || has(words, talk + #"(?:is|are) it\b"#)
        let aboutSomethingElse = has(words, talk + outward) || (has(words, talk + asking) && HelperPlan.named(in: words, installed: installed).isEmpty)

        // One command is enough. A time anywhere in it schedules it; the time is read back and asked, so nothing
        // runs at a time the owner didn't hear.
        let times = ranges(of: HelperWhen.phrase, in: words)
        guard let r = times.first else {
            switch plan(words, installed: installed, asking: question || aboutSomethingElse) {
            case nil: return aboutSomethingElse ? nil : .say(refuses(words) ? refused : soundsTimed(words) ? example : notSure)
            case .say(let line)?: return .say(line)
            // Sounds timed but no time that can be read ("half past six", "later"): don't start now.
            case .start(let p)?: return soundsTimed(words) ? .say(example) : .now(p)
            }
        }
        let rest = tidy(String(words[..<r.lowerBound]) + " " + String(words[r.upperBound...]))
        switch plan(rest, installed: installed, asking: question || aboutSomethingElse) {
        case nil: return aboutSomethingElse ? nil : .say(refuses(words) ? refused : example)
        case .say(let line)?: return .say(line)
        case .start(let p)?:
            guard times.count == 1, !soundsTimed(p.task), let when = HelperWhen(String(words[r])), let next = when.next(after: now, calendar: calendar) else { return .say(example) }
            return .at(HelperPlan(task: p.task, apps: p.apps, words: words),
                       Timing(date: next.date, time: next.time, days: when.days, minutes: when.minutes))
        }
    }

    private static func ranges(of pattern: String, in s: String) -> [Range<String.Index>] {
        var out: [Range<String.Index>] = [], from = s.startIndex
        while let r = s.range(of: pattern, options: [.regularExpression, .caseInsensitive], range: from..<s.endIndex), !r.isEmpty {
            out.append(r); from = r.upperBound
        }
        return out
    }

    /// What is left once the time is cut out.
    private static func tidy(_ s: String) -> String {
        s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .replacingOccurrences(of: #"\s+([,.!?])"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"\b(and|then)(?:\s+\1)+\b"#, with: "$1", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
    }

    private static func refuses(_ words: String) -> Bool {
        words.range(of: #"\b(?:don'?t|don’t|do not|never|not)\s+(?:\w+\s+){0,2}take[\s-]?over"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The take over asked for, wherever in the command the words "take over" sit. nil: they aren't an order.
    private static func plan(_ words: String, installed: [String], asking: Bool) -> HelperStart? {
        if refuses(words) { return nil }
        if let direct = HelperPlan.parse(words, installed: installed) { return direct }
        guard !asking, let r = words.range(of: #"\btake[\s-]?over\b(?:\s+(?:my|the)\s+(?:mouse|screen|mac|computer|keyboard)(?:\s+and\s+(?:keyboard|mouse))?)?"#,
                                         options: [.regularExpression, .caseInsensitive]) else { return nil }
        let before = String(words[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
        // An order to her: it opens a clause, follows "and", "then" and the like or "you …", or follows an app's name.
        // "Sam will take over" and "the take over" are not.
        let lead = before.lowercased()
        let ordered = lead.isEmpty || lead.range(of: #"(?:[,.;!?]|\b(?:and|then|now|please|\#(Called.regex)|just|go|also|so|okay|you(?: (?:should|to|can|could|will|just|may))?))$"#, options: .regularExpression) != nil
            || installed.contains { lead.hasSuffix($0.lowercased()) }
        guard ordered else { return nil }
        let head = before.replacingOccurrences(of: #"[\s,.;]*(?:\b(?:and|then|now|please|just|go|also|so)\b[\s,.]*)*(?:\b(?:i think|i want|i need|can|could|will|would|how about|when)\b[^,.]*?\byou\b[^,.]*)?[\s,.;]*(?:\b(?:and|then)\b)?[\s,]*$"#,
                                              with: "", options: [.regularExpression, .caseInsensitive])
        let tail = String(words[r.upperBound...]).replacingOccurrences(of: #"^[\s,.]*(?:(?:and|to)\b[\s,]*)?"#, with: "", options: .regularExpression)
        let task = [head, tail].map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " ,.")) }.filter { !$0.isEmpty }.joined(separator: " and ")
        let apps = HelperPlan.named(in: task, installed: installed, atStart: false)
        if let never = apps.first(where: HandRules.isNever) { return .say("I won't take over \(never). Do that part yourself.") }
        guard !apps.isEmpty else { return .say("Which app should I work in? Say take over again and name it.") }
        return .start(HelperPlan(task: task, apps: apps, words: words))
    }

    static func when(_ t: Timing, now: Date, calendar: Calendar) -> String {
        if let m = t.minutes { return "once, in \(m) minute\(m == 1 ? "" : "s")" }
        let at = ScheduledSend.clock(t.time)
        if t.days != "once" { return ScheduledSend.when(t.time, t.days, minutes: nil, date: nil) }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: t.date)).day ?? 0
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = calendar.timeZone; f.dateFormat = "EEEE"
        return "once, \(days == 0 ? "today" : days == 1 ? "tomorrow" : "on " + f.string(from: t.date)) at \(at)"
    }

    /// Always asked, in these words; the start makes the spoken yes-or-no ask twice at most.
    static func question(_ plan: HelperPlan, _ t: Timing, now: Date, calendar: Calendar) -> String {
        "\(ScheduledSend.questionStart)take over, \(when(t, now: now, calendar: calendar)), in \(plan.apps.joined(separator: " and ")):\n\"\(plan.task)\"\nYes or no?"
    }

    /// Asks, and saves only on a yes. Returns what to say.
    public static func schedule(_ plan: HelperPlan, _ t: Timing, store: MemoryStore, now: Date, calendar: Calendar,
                                confirm: @Sendable (String) async -> Bool) async -> String {
        func refused(_ error: Error) -> String {
            switch error {
            case MemoryStore.JobRefused.tooMany: "There are five take overs waiting already. Cancel one first."
            case MemoryStore.Refused.isPrivate(let why): "I didn't set it: that looks like \(why), and I don't keep those."
            default: "I couldn't save that take over."
            }
        }
        do { try await store.checkHelper(words: plan.words) } catch { return refused(error) }
        guard await confirm(question(plan, t, now: now, calendar: calendar)) else { return "Okay, I didn't set it." }
        // "In 3 minutes" counts from the yes.
        let next = t.minutes.map { _ in t.date.addingTimeInterval(max(0, Date().timeIntervalSince(now))) } ?? t.date
        do { try await store.addHelper(task: plan.task, apps: plan.apps, words: plan.words, time: t.time, days: t.days, next: next) } catch { return refused(error) }
        return "Set. Keep your Mac unlocked and Almost Human open; I'll warn you before I start."
    }

    static func line(_ h: TimedHelper, calendar: Calendar) -> String {
        let t = Timing(date: h.next, time: h.time.isEmpty ? clockTime(h.next, calendar) : h.time, days: h.days, minutes: nil)
        return "\(when(t, now: Date(), calendar: calendar)), in \(h.apps.joined(separator: " and ")): \(h.task)"
    }

    private static func clockTime(_ d: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    public static func listLine(store: MemoryStore, calendar: Calendar) async -> String {
        let all = (try? await store.timedHelpers()) ?? []
        guard !all.isEmpty else { return "No take overs are waiting." }
        return all.map { line($0, calendar: calendar) }.joined(separator: ". Next: ")
    }

    private static func split(_ s: String) -> [String] { s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }

    /// One waiting: that one. Several: all of them if asked, or the only one the words pick out.
    public static func cancel(_ words: String, store: MemoryStore, calendar: Calendar) async -> String {
        let all = (try? await store.timedHelpers()) ?? []
        guard !all.isEmpty else { return "No take overs are waiting." }
        var hits = all
        if words.range(of: #"\ball\b"#, options: [.regularExpression, .caseInsensitive]) == nil {
            let filler: Set<String> = ["cancel", "delete", "remove", "the", "my", "a", "take", "over", "overs", "takeover", "takeovers", "please", "can", "you", "scheduled", "waiting", "in", "at", "for", "one", "that", "pm", "am", "p", "m"]
            let want = Set(split(words)).subtracting(filler)
            if !want.isEmpty {
                hits = all.filter { want.isSubset(of: Set(split(line($0, calendar: calendar)))) }
            }
            if hits.count != 1 { return "I didn't cancel anything. Waiting: " + all.map { line($0, calendar: calendar) }.joined(separator: ". Next: ") }
        }
        for h in hits { try? await store.removeHelper(id: h.id) }
        return hits.count == 1 ? "Cancelled that take over." : "Cancelled all \(hits.count) take overs."
    }
}
