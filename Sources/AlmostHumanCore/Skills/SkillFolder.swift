import Foundation

/// The owner's skills: one text file each, in a folder they can open. The file name is the skill's name.
public struct SkillFolder: Sendable {
    public static let maxLength = 4000, maxSkills = 50
    public let dir: URL

    public init(_ dir: URL) { self.dir = dir }

    /// Plain files ending in .md only: no hidden files and no links, which could point anywhere.
    private func files() -> [(name: String, url: URL)] {
        let found = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])) ?? []
        var seen: Set<String> = []
        return found.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { url in
            guard url.pathExtension.lowercased() == "md", (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return nil }
            let name = MemoryStore.spoken(url.deletingPathExtension().lastPathComponent)
            guard MemoryStore.isSkillName(name), seen.insert(name).inserted else { return nil }
            return (name, url)
        }.prefix(Self.maxSkills).map { $0 }
    }

    public func names() -> [String] { files().map(\.name).sorted() }

    /// The steps as written, or nil when there is no such skill or it can't be read as text.
    public func text(_ name: String) -> String? {
        guard let url = files().first(where: { $0.name == name })?.url else { return nil }
        return (try? String(contentsOf: url, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True when something already sits where this skill would be written, listed or not.
    func taken(_ name: String) -> Bool {
        names().contains(name) || (try? FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent("\(name).md").path)) != nil
    }

    func write(_ name: String, _ text: String) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = files().first { $0.name == name }?.url ?? dir.appendingPathComponent("\(name).md")
        try (text + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    func trash(_ name: String) throws -> Bool {
        guard let url = files().first(where: { $0.name == name })?.url else { return false }
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        return true
    }
}
