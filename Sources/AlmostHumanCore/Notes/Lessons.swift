import Foundation

/// Lesson notes: after Almost Human explains something she asks whether to save it, and on a yes writes a detailed note
/// into `~/Documents/Almost Human Notes/Lessons`. One file per topic; a follow-up on the same topic is added to it.
/// The dashboard's Tutor tab lists them, newest first.
public struct Lessons: Sendable {
    public let home: String
    public var folder: String { Notebook(home: home).folder + "/Lessons" }
    static let maxNote = 40_000

    public init(home: String) { self.home = home }

    /// For her instructions: ask after every explanation, save only on a yes.
    public static func rule(_ owner: String) -> String {
        "- After you finish explaining or teaching something (anything you drew), end with exactly this question: \"Should I save this as a note?\" (in a lesson with more topics: \"Should I save this as a note before we go on?\"). "
            + "If \(owner) says yes, call save_lesson once with detailed notes of everything you just explained, then say only \"Saved.\" If they say no or move on, don't save and don't ask again for that explanation. Never save without their yes."
    }

    public struct Item: Sendable, Equatable {
        public let title: String, path: String, modified: Date
    }

    /// Saved lessons, newest first.
    public func list() -> [Item] {
        let fm = FileManager.default
        let root = PathRules.resolved(folder)
        return ((try? fm.contentsOfDirectory(atPath: folder)) ?? []).compactMap { name -> Item? in
            let path = folder + "/" + name
            guard name.lowercased().hasSuffix(".md"), !name.hasPrefix("."), PathRules.resolved(path).hasPrefix(root + "/"),
                  let attrs = try? fm.attributesOfItem(atPath: path), attrs[.type] as? FileAttributeType == .typeRegular else { return nil }
            return Item(title: String(name.dropLast(3)), path: path, modified: attrs[.modificationDate] as? Date ?? .distantPast)
        }.sorted { $0.modified > $1.modified }
    }

    public func text(_ item: Item) -> String {
        guard let data = FileManager.default.contents(atPath: item.path), data.count <= Self.maxNote * 20 else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    public func tool() -> ToolSpec {
        ToolSpec(
            declaration: ToolDeclaration(
                name: "save_lesson",
                description: "Save what you just explained as a lesson note, only after the owner said yes to \"Should I save this as a note?\". topic: a short name (e.g. Python classes); the same topic adds to the same note. note: detailed notes in markdown, written to read later: a one-line summary, a section for each step or idea with a fuller explanation than you said aloud, any code in ``` blocks with what each part does, one worked example, and the key terms with what each means. Never passwords, keys, card or ID numbers.",
                parameters: .object([
                    "topic": .string("The lesson's name, a few words"),
                    "note": .string("The detailed notes, in markdown"),
                ], required: ["topic", "note"])),
            timeout: .seconds(20),
            classify: { _ in .act },
            run: { a, _ in
                do { return try save(topic: a["topic"]?.stringValue ?? "", note: a["note"]?.stringValue ?? "") }
                catch { return .failed("I couldn't save the note: \(error.localizedDescription)") }
            })
    }

    func save(topic: String, note: String) throws -> ToolResult {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty else { return .failed("There was nothing to save.") }
        guard note.count <= Self.maxNote else { return .failed("That note is too long; save a shorter one.") }
        let name = Notebook.clean(topic)
        guard !name.isEmpty else { return .failed("What should the note be called?") }
        if let why = MemoryFilter.refusal(note) ?? MemoryFilter.refusal(name) { return .failed("Not saved: that looks like \(why), and I don't keep those.") }
        let fm = FileManager.default
        try Notebook(home: home).prepare()
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let existing = ((try? fm.contentsOfDirectory(atPath: folder)) ?? []).first { $0.lowercased() == name.lowercased() + ".md" }
        let path = folder + "/" + (existing ?? name + ".md")
        guard PathRules.resolved(path).hasPrefix(PathRules.resolved(folder) + "/"),
              !PathRules.check(path, mode: .write(exists: false), home: home).verdict.isBlock else { return .failed("I don't write to a file by that name.") }
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX"); stamp.dateFormat = "d MMM yyyy, HH:mm"
        let section = "_\(stamp.string(from: Date()))_\n\n\(note)\n"
        if let attrs = try? fm.attributesOfItem(atPath: path) {
            // A link would carry the words somewhere else.
            guard attrs[.type] as? FileAttributeType == .typeRegular, (attrs[.referenceCount] as? Int ?? 1) == 1,
                  let h = FileHandle(forWritingAtPath: path) else { return .failed("\(name) isn't a plain note file, so I left it alone.") }
            defer { try? h.close() }
            try h.seekToEnd()
            try h.write(contentsOf: Data("\n---\n\n\(section)".utf8))
        } else {
            try "# \(name)\n\n\(section)".write(toFile: path, atomically: true, encoding: .utf8)
        }
        return .ok("Saved the lesson note \"\(name)\". It's in the dashboard under Tutor.")
    }
}
