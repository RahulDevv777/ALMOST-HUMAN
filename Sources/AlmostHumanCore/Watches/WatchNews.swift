import Foundation

/// Watch reports that couldn't be said yet (she was talking or busy). A report is only worth hearing while it is
/// current: only the newest per watch waits, and one whose watch was stopped is never said.
public struct WatchNews: Sendable {
    /// A status update ("gold is at ...") that couldn't be said within this many seconds is no longer news.
    public static let fresh: TimeInterval = 15
    private struct Item { let id: Int64; let line: String; let at: Date; let keep: Bool }
    private var waiting: [Item] = []
    public init() {}

    public var isEmpty: Bool { waiting.isEmpty }

    /// keep: an alert (a condition came true, something new) waits until it can be said; a status update goes stale.
    public mutating func add(_ id: Int64, _ line: String, at: Date = Date(), keep: Bool = false) {
        waiting.removeAll { $0.id == id }
        waiting.append(Item(id: id, line: line, at: at, keep: keep))
    }

    public mutating func drop(_ id: Int64) { waiting.removeAll { $0.id == id } }

    /// They closed Almost Human: status updates waiting to be said are thrown away, alerts stay.
    public mutating func dropStatus() { waiting.removeAll { !$0.keep } }

    /// The next update to say, oldest first; stale status updates and those of stopped watches are thrown away.
    public mutating func next(existing: Set<Int64>, now: Date = Date()) -> (id: Int64, line: String)? {
        waiting.removeAll { !existing.contains($0.id) || (!$0.keep && now.timeIntervalSince($0.at) > Self.fresh) }
        guard !waiting.isEmpty else { return nil }
        let i = waiting.removeFirst()
        return (i.id, i.line)
    }
}

public enum WatchReport {
    /// What she says on the Mac: the first sentence of the finding, at most about 160 characters.
    public static func short(_ says: String) -> String {
        var t = says.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        if let r = t.range(of: #"(?<=[a-z0-9%)\]])[.!?](\s|$)"#, options: [.regularExpression, .caseInsensitive]) { t = String(t[..<r.lowerBound]) }
        if t.count > 160 {
            t = String(t.prefix(160))
            if let space = t.lastIndex(of: " ") { t = String(t[..<space]) }
        }
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: " .,;:"))
        return t.isEmpty ? t : t + "."
    }
}
