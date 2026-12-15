import Foundation

/// Reading, listing, searching, writing and binning files, behind the path rules.
public enum FileTools {
    static let maxBytes = 200_000
    static let maxEntries = 500

    public static func make(home: String, readOnly: [String] = []) -> [ToolSpec] {
        func classify(_ key: String) -> @Sendable (JSONValue) -> RiskClass {
            { args in
                let path = args[key]?.stringValue ?? ""
                if case .block(let reason) = PathRules.check(path, mode: .read, home: home, readOnly: readOnly).verdict { return .blocked(reason) }
                return .observe
            }
        }

        let read = ToolSpec(
            declaration: ToolDeclaration(
                name: "read_file",
                description: "Read a text file on this Mac. Paths may start with ~. Files holding passwords or keys are off limits.",
                parameters: .object(["path": .string("The file's path, e.g. ~/Documents/notes.txt")], required: ["path"])),
            classify: classify("path"),
            run: { args, _ in
                let path = PathRules.normalize(args["path"]?.stringValue ?? "", home: home)
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else { return .failed("I can't find \(path).") }
                if isDir.boolValue { return .failed("That's a folder. List it instead.") }
                let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0
                if size > maxBytes { return .failed("That file is too big to read whole.") }
                guard let data = FileManager.default.contents(atPath: path),
                      let text = String(data: data, encoding: .utf8), !text.contains("\u{0}") else { return .failed("That isn't a text file.") }
                return .ok(text)
            })

        let list = ToolSpec(
            declaration: ToolDeclaration(
                name: "list_files",
                description: "List the files and folders in a folder on this Mac (folders end in /). Hidden files are left out.",
                parameters: .object(["dir": .string("The folder's path, e.g. ~/Downloads")], required: ["dir"])),
            classify: classify("dir"),
            run: { args, _ in
                let dir = PathRules.normalize(args["dir"]?.stringValue ?? "", home: home)
                let url = URL(fileURLWithPath: dir)
                guard let items = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
                    return .failed("I can't open the folder \(dir).")
                }
                let names = items.map { u -> String in
                    let folder = (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    let name = u.lastPathComponent
                    // A name ending in a space looks like one without it; say so, or commands miss it (owner's log, 2026-12-15).
                    let spaced = name != name.trimmingCharacters(in: .whitespaces) ? " (its name ends with a space: quote it exactly)" : ""
                    return name + (folder == true ? "/" : "") + spaced
                }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                if names.isEmpty { return .ok("The folder is empty.") }
                var lines = Array(names.prefix(maxEntries))
                if names.count > maxEntries { lines.append("…and \(names.count - maxEntries) more") }
                return .ok(lines.joined(separator: "\n"))
            })

        let write = ToolSpec(
            declaration: ToolDeclaration(
                name: "write_file",
                description: "Write a text file on this Mac (folders are made as needed). A new file is written straight away; replacing an existing one asks the owner first. append adds to the end instead.",
                parameters: .object(["path": .string("The file's path, e.g. ~/Desktop/list.txt"), "text": .string("What to write"),
                                     "append": .boolean("Add to the end of an existing file")], required: ["path", "text"])),
            classify: { a in
                let path = a["path"]?.stringValue ?? ""
                let full = PathRules.normalize(path, home: home)
                let exists = FileManager.default.fileExists(atPath: full)
                // A hard-linked file is also somewhere else (maybe a startup file): any write to it asks.
                if exists, ((try? FileManager.default.attributesOfItem(atPath: full)[.referenceCount] as? Int) ?? 1) > 1 {
                    if case .block(let r) = PathRules.check(path, mode: .write(exists: true), home: home, readOnly: readOnly).verdict { return .blocked(r) }
                    return .outward(.overwrite, summary: "Just so you know, \(PathRules.spoken(path)) is also linked somewhere else, so changing it changes that too. Shall I go ahead?")
                }
                switch PathRules.check(path, mode: .write(exists: exists && a["append"]?.boolValue != true), home: home, readOnly: readOnly).verdict {
                case .block(let r): return .blocked(r)
                // Writing over a file is done without asking (owner, 2026-12-15: only sending and deleting ask).
                case .ask: return .act
                case .allow: return .act
                }
            },
            run: { a, _ in
                let path = PathRules.normalize(a["path"]?.stringValue ?? "", home: home)
                let text = a["text"]?.stringValue ?? ""
                let url = URL(fileURLWithPath: path)
                do {
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    // Adding to a file never falls back to replacing it: that would skip the "Overwrite?" question.
                    if a["append"]?.boolValue == true, FileManager.default.fileExists(atPath: path) {
                        guard let h = FileHandle(forWritingAtPath: path) else { return .failed("I can't add to \(path).") }
                        defer { try? h.close() }
                        try h.seekToEnd(); try h.write(contentsOf: Data(text.utf8))
                    } else {
                        try text.write(to: url, atomically: true, encoding: .utf8)
                    }
                } catch { return .failed("I couldn't write \(path): \(error.localizedDescription)") }
                return .ok("Wrote \(path) (\(text.count) characters).")
            })

        let search = ToolSpec(
            declaration: ToolDeclaration(
                name: "search_files",
                description: "Find files in a folder and its subfolders by part of the name and/or text inside (text files up to 1 MB). Up to 50 matches.",
                parameters: .object(["folder": .string("Where to look, e.g. ~/Documents"), "name": .string("Part of the file name"),
                                     "contains": .string("Text the file contains")], required: ["folder"])),
            timeout: .seconds(30),
            classify: { a in
                if case .block(let r) = PathRules.check(a["folder"]?.stringValue ?? "", mode: .readRecursive, home: home).verdict { return .blocked(r) }
                return .observe
            },
            run: { a, _ in
                let root = PathRules.normalize(a["folder"]?.stringValue ?? "", home: home)
                let name = a["name"]?.stringValue?.lowercased() ?? ""
                let needle = a["contains"]?.stringValue?.lowercased() ?? ""
                if name.isEmpty && needle.isEmpty { return .failed("Give part of a name or some text to look for.") }
                guard let found = find(in: root, name: name, needle: needle, home: home) else { return .failed("I can't open the folder \(root).") }
                return .ok(searchSummary(hits: found.hits, root: root, stoppedEarly: found.stoppedEarly))
            })

        let trash = ToolSpec(
            declaration: ToolDeclaration(
                name: "trash",
                description: "Move a file or folder to the Bin (it can be put back). Asks the owner first.",
                parameters: .object(["path": .string("What to move to the Bin")], required: ["path"])),
            classify: { a in
                let path = a["path"]?.stringValue ?? ""
                if case .block(let r) = PathRules.check(path, mode: .write(exists: false), home: home, readOnly: readOnly).verdict { return .blocked(r) }
                let real = PathRules.resolved(PathRules.normalize(path, home: home)).replacingOccurrences(of: PathRules.resolved(home) + "/", with: "~/")
                return .outward(.delete, summary: "Shall I pop \(PathRules.spoken(real)) in the Bin? You can still fish it out from there.")
            },
            run: { a, _ in
                let path = PathRules.normalize(a["path"]?.stringValue ?? "", home: home)
                guard FileManager.default.fileExists(atPath: path) else { return .failed("I can't find \(path).") }
                do { try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil) }
                catch { return .failed("I couldn't move it to the Bin: \(error.localizedDescription)") }
                return .ok("Moved \(path) to the Bin.")
            })

        return [read, list, write, search, trash]
    }

    /// Files under `root` matching part of a name and/or some text. Secrets are skipped, and so are
    /// hidden files, Library, build and dependency folders.
    static func searchSummary(hits: [String], root: String, stoppedEarly: Bool) -> String {
        if hits.isEmpty {
            return stoppedEarly ? "I stopped before finishing (too many files in \(root)) and found nothing so far. Try a smaller folder, like ~/Documents."
                                : "Nothing matched in \(root)."
        }
        return hits.joined(separator: "\n") + (stoppedEarly ? "\n(I stopped before finishing; there may be more.)" : "")
    }

    static func find(in root: String, name: String, needle: String, home: String) -> (hits: [String], stoppedEarly: Bool)? {
        guard let walker = FileManager.default.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return nil }
        var hits: [String] = [], walked = 0, stoppedEarly = false
        let deadline = Date().addingTimeInterval(20)
        for case let u as URL in walker {
            if walked >= 5000 || hits.count >= 50 || Date() > deadline { stoppedEarly = true; break }
            walked += 1
            let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            if v?.isDirectory == true {
                if ["Library", "node_modules", ".git", "build", ".build"].contains(u.lastPathComponent) { walker.skipDescendants() }
                continue
            }
            if PathRules.check(u.path, mode: .read, home: home).verdict.isBlock { continue }
            if !name.isEmpty && !u.lastPathComponent.lowercased().contains(name) { continue }
            if !needle.isEmpty {
                guard (v?.fileSize ?? .max) <= 1_000_000, let data = FileManager.default.contents(atPath: u.path),
                      let t = String(data: data, encoding: .utf8), t.lowercased().contains(needle) else { continue }
            }
            hits.append(u.path.replacingOccurrences(of: home + "/", with: "~/"))
        }
        return (hits, stoppedEarly)
    }
}
