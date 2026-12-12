import Foundation

/// Notes still to be finished (`- [ ]` lines in the user's notes) and the evening reminder about them.
/// Finishing one only ticks its box; nothing is removed.
extension Notebook {
    public struct Item: Sendable, Equatable { public let note: String, line: Int, text: String }

    public func pending() -> [Item] {
        files().filter { !$0.name.contains("/") }.flatMap { file -> [Item] in
            guard let body = text(at: file.path) else { return [] }
            return body.components(separatedBy: "\n").enumerated().compactMap { n, line in
                guard line.hasPrefix(Self.box) else { return nil }
                let said = line.dropFirst(Self.box.count).replacingOccurrences(of: #"^\d{4}-\d\d-\d\d \d\d:\d\d "#, with: "", options: .regularExpression)
                return Item(note: file.name, line: n, text: said)
            }
        }
    }

    static let box = "- [ ] "
    /// Words about finishing, which name no note.
    private static let finishing: Set<String> = ["done", "finished", "finish", "completed", "complete", "mark", "tick", "note", "item", "task",
        "pending", "already", "one", "off", "all", "those", "which", "said"]

    func done(words: String, all: Bool) throws -> ToolResult {
        let open = pending()
        if open.isEmpty { return .ok("Nothing is pending.") }
        if all {
            try tick(open)
            return .ok("Marked all \(open.count) as done:\n" + Self.listed(open))
        }
        let want = Habits.words(words).subtracting(Self.finishing)
        guard !want.isEmpty else { return .failed("Which one?\n" + Self.listed(open)) }
        let scored = open.map { (item: $0, score: want.intersection(Habits.words($0.text + " " + $0.note)).count) }
        let best = scored.map(\.score).max() ?? 0
        // At least half of what they said has to be in the note.
        guard best > 0, best * 2 >= want.count else { return .failed("None of the pending notes matches that. Pending:\n" + Self.listed(open)) }
        let hits = scored.filter { $0.score == best }.map(\.item)
        guard hits.count == 1 else { return .failed("Nothing ticked: several match. Ask which:\n" + Self.listed(hits)) }
        try tick(hits)
        return .ok("Marked as done: \(hits[0].text)")
    }

    static func listed(_ items: [Item]) -> String {
        items.prefix(30).map { "- \($0.text) (\(($0.note as NSString).deletingPathExtension))" }.joined(separator: "\n")
    }

    private func tick(_ items: [Item]) throws {
        let day = Self.day(Date(), .current)
        for (note, ticked) in Dictionary(grouping: items, by: \.note) {
            let path = folder + "/" + note
            // A link would carry the change somewhere else.
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: path), attrs[.type] as? FileAttributeType == .typeRegular,
                  (attrs[.referenceCount] as? Int ?? 1) == 1, let body = text(at: path) else { throw CocoaError(.fileWriteNoPermission) }
            var lines = body.components(separatedBy: "\n")
            for item in ticked where lines.indices.contains(item.line) && lines[item.line].hasPrefix(Self.box) {
                lines[item.line] = "- [x] " + lines[item.line].dropFirst(Self.box.count) + " (done \(day))"
            }
            try lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
    }

    // MARK: the evening reminder

    struct Evening: Codable { var time = "21:00", on = true, said = "" }
    private var eveningFile: URL { URL(fileURLWithPath: home + "/Library/Application Support/Almost Human/evening.json") }

    /// Whether notes have ever been used here. Until then nothing in Documents is opened unasked,
    /// so macOS never asks about the folder out of nowhere.
    func used() -> Bool { FileManager.default.fileExists(atPath: eveningFile.path) }
    func markUsed() throws { if !used() { try save(Evening()) } }

    func evening() -> Evening {
        (try? Data(contentsOf: eveningFile)).flatMap { try? JSONDecoder().decode(Evening.self, from: $0) } ?? Evening()
    }

    private func save(_ e: Evening) throws {
        try FileManager.default.createDirectory(at: eveningFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(e).write(to: eveningFile, options: .atomic)
    }

    /// "on", "off" or a new time as "20:00".
    func setEvening(_ value: String) throws -> ToolResult {
        var e = evening()
        switch value.lowercased() {
        case "off": e.on = false
        case "on": e.on = true
        default:
            guard value.range(of: #"^([01]?\d|2[0-3]):[0-5]\d$"#, options: .regularExpression) != nil else {
                return .failed("Give the time as 20:00, or on, or off.")
            }
            e.time = value.count == 4 ? "0" + value : value; e.on = true; e.said = ""
        }
        try save(e)
        return .ok(e.on ? "I'll say what's pending every day at \(e.time)." : "The evening reminder is off.")
    }

    private static func day(_ d: Date, _ zone: TimeZone) -> String {
        var c = Calendar(identifier: .gregorian); c.timeZone = zone
        let p = c.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", p.year!, p.month!, p.day!)
    }

    /// What to say now, if the reminder is due: on, past its time today, not yet said today, and something pending.
    /// The notes are only opened once the time has come.
    public func eveningMessage(now: Date = Date(), calendar: Calendar = .current) -> String? {
        let e = evening()
        let t = calendar.dateComponents([.hour, .minute], from: now)
        guard used(), e.on, e.said != Self.day(now, calendar.timeZone), String(format: "%02d:%02d", t.hour!, t.minute!) >= e.time else { return nil }
        let open = pending()
        guard !open.isEmpty else { return nil }
        let some = open.prefix(5).map(\.text).joined(separator: "; ")
        let more = open.count > 5 ? ", and \(open.count - 5) more" : ""
        // Never her own wake words: she must not call herself.
        return "Before the day ends, you still have \(open.count) pending note\(open.count == 1 ? "" : "s"): \(some)\(more)."
            .replacingOccurrences(of: #"(?i)hey,? \#(Called.regex)"#, with: "", options: .regularExpression)
    }

    public func eveningSaid(now: Date = Date(), calendar: Calendar = .current) {
        var e = evening()
        e.said = Self.day(now, calendar.timeZone)
        try? save(e)
    }
}
