import Foundation

/// How many words her ears got wrong in the hearing test: the owner reads known sentences, and each one written down
/// is compared word by word (owner, 2026-12-16: "the words are highly incorrect, from the bed or the desk").
public enum HearingScore {
    private static let numbers = ["0": "zero", "1": "one", "2": "two", "3": "three", "4": "four", "5": "five", "6": "six",
                                  "7": "seven", "8": "eight", "9": "nine", "10": "ten", "11": "eleven", "12": "twelve"]

    /// Lower case, no punctuation, small numbers as words ("6" and "six" are the same).
    public static func words(_ s: String) -> [String] {
        let kept = s.lowercased().map { $0.isLetter || $0.isNumber || $0 == "'" ? $0 : " " }
        return String(kept).split(separator: " ").map { w in
            let t = w.trimmingCharacters(in: CharacterSet(charactersIn: "'"))
            return numbers[t] ?? t
        }.filter { !$0.isEmpty }
    }

    /// Words wrong, missing or added: the fewest changes that turn what was heard into what was said.
    public static func errors(said: String, heard: String) -> Int {
        let a = words(said), b = words(heard)
        guard !a.isEmpty else { return b.count }
        guard !b.isEmpty else { return a.count }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var next = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                next[j] = min(row[j] + 1, next[j - 1] + 1, row[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            row = next
        }
        return row[b.count]
    }

    /// One way of listening, over all its readings: wrong words out of all words said.
    public struct Tally: Codable, Sendable, Equatable {
        public var wrong = 0, total = 0
        public init() {}
        public mutating func add(said: String, heard: String) {
            wrong += errors(said: said, heard: heard)
            total += words(said).count
        }
        /// Percent wrong, rounded.
        public var percent: Int { total == 0 ? 0 : Int((Double(wrong) * 100 / Double(total)).rounded()) }
    }
}

/// One reading in the test, and what each way of listening made of it. Kept on this Mac only.
public struct HearingReading: Codable, Sendable {
    public let place: String, cleanup: Bool, said: String
    public let heard: String, heardWithHints: String
    /// How loud the voice reached the Mac, in decibels below full scale (closer to 0 is louder).
    public let loudness: Double
    public init(place: String, cleanup: Bool, said: String, heard: String, heardWithHints: String, loudness: Double) {
        self.place = place; self.cleanup = cleanup; self.said = said; self.heard = heard; self.heardWithHints = heardWithHints; self.loudness = loudness
    }
}

public enum HearingReport {
    public struct Line: Sendable, Equatable {
        public let place: String, cleanup: Bool, hints: Bool
        public let tally: HearingScore.Tally
        public let loudness: Double
    }

    /// Every place × way of listening, with its tally and average loudness.
    public static func lines(_ readings: [HearingReading]) -> [Line] {
        var out: [Line] = []
        for place in readings.map(\.place).uniqued() {
            for cleanup in [true, false] {
                let these = readings.filter { $0.place == place && $0.cleanup == cleanup }
                guard !these.isEmpty else { continue }
                let loud = these.map(\.loudness).reduce(0, +) / Double(these.count)
                for hints in [false, true] {
                    var t = HearingScore.Tally()
                    for r in these { t.add(said: r.said, heard: hints ? r.heardWithHints : r.heard) }
                    out.append(Line(place: place, cleanup: cleanup, hints: hints, tally: t, loudness: (loud * 10).rounded() / 10))
                }
            }
        }
        return out
    }

    /// The way of listening with the fewest wrong words over every place: (cleanup, hints).
    public static func best(_ readings: [HearingReading]) -> (cleanup: Bool, hints: Bool)? {
        let ls = lines(readings)
        guard !ls.isEmpty else { return nil }
        // A tie keeps what she has now (noise removal on, no hints): change only for fewer wrong words.
        let ways: [(cleanup: Bool, hints: Bool)] = [(true, false), (true, true), (false, false), (false, true)]
        var bestWay: (cleanup: Bool, hints: Bool)?, bestRate = Double.infinity
        for w in ways {
            let these = ls.filter { $0.cleanup == w.cleanup && $0.hints == w.hints }
            guard !these.isEmpty else { continue }
            let rate = Double(these.map(\.tally.wrong).reduce(0, +)) / Double(max(these.map(\.tally.total).reduce(0, +), 1))
            if rate < bestRate { bestRate = rate; bestWay = w }
        }
        return bestWay
    }

    /// Decibels below full scale of the loudest tenth of a second: how strongly the voice reached the mic.
    public static func loudness(_ samples: [Float]) -> Double {
        let step = 1600
        guard samples.count >= step else { return -100 }
        var top: Float = 0
        var i = 0
        while i + step <= samples.count {
            var sum: Float = 0
            for s in samples[i..<(i + step)] { sum += s * s }
            top = max(top, (sum / Float(step)).squareRoot())
            i += step
        }
        return top > 0 ? Double(20 * log10(top)) : -100
    }
}

private extension Array where Element: Hashable {
    func uniqued() -> [Element] { var seen = Set<Element>(); return filter { seen.insert($0).inserted } }
}

/// What the owner reads, where, and the words given to Whisper as hints.
public enum HearingTest {
    public static let places = ["your desk", "your bed"]

    /// Everyday requests, with words her ears got wrong before ("close Safari"), and her name.
    public static func sentences(name: String) -> [String] {
        ["Remind me to drink water at six in the evening.",
         "Open Safari and search for the weather in London.",
         "What's on my calendar tomorrow morning?",
         "Close Safari and open my Downloads folder.",
         "Hey \(name), play some calm music on YouTube."]
    }

    /// Her name and the app names people say to her most.
    public static func hints(name: String) -> String {
        "\(name). Safari, Notes, Calendar, Reminders, Finder, Downloads, YouTube, WhatsApp, Spotify, Messages, Mail."
    }

    /// One line per way of listening, for the owner: "Your desk, noise removal on: 12% of words wrong (with hints 8%)."
    public static func describe(_ lines: [HearingReport.Line]) -> [String] {
        var out: [String] = []
        for l in lines where !l.hints {
            let hinted = lines.first { $0.place == l.place && $0.cleanup == l.cleanup && $0.hints }
            out.append("\(l.place.prefix(1).uppercased() + l.place.dropFirst()), noise removal \(l.cleanup ? "on" : "off"): \(l.tally.percent)% of words wrong"
                       + (hinted.map { " (with hints \($0.tally.percent)%)" } ?? "") + ", voice at \(Int(l.loudness)) dB.")
        }
        return out
    }
}
