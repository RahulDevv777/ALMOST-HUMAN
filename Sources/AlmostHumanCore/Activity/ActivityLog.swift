import Foundation

public struct ActivityEvent: Sendable, Equatable {
    public enum Kind: String, Sendable { case heard, reply, toolStart, toolEnd, notice, error }

    public var id: Int64?
    public var at: Date
    public var turn: Int
    public var kind: Kind
    public var data: JSONValue

    public init(id: Int64? = nil, at: Date, turn: Int, kind: Kind, data: JSONValue) {
        self.id = id; self.at = at; self.turn = turn; self.kind = kind; self.data = data
    }
}

/// What Almost Human heard, said and did, in a local SQLite file. The app's Activity window reads it, and it is
/// the documented read-only feed for any dashboard (schema: events(id, at, turn, kind, data)).
public actor ActivityLog {
    private let db: SQLiteDB

    public init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        db = try SQLiteDB(path: url.path)
        try db.exec("PRAGMA journal_mode=WAL; PRAGMA user_version=1; CREATE TABLE IF NOT EXISTS events(id INTEGER PRIMARY KEY, at REAL NOT NULL, turn INTEGER NOT NULL, kind TEXT NOT NULL, data TEXT NOT NULL);")
    }

    public func record(_ e: ActivityEvent) throws {
        try db.run("INSERT INTO events(at, turn, kind, data) VALUES (?, ?, ?, ?)",
                   [.double(e.at.timeIntervalSince1970), .int(Int64(e.turn)), .text(e.kind.rawValue), .text(Redactor.args(e.data).encoded())])
    }

    /// Newest first.
    public func recent(limit: Int) throws -> [ActivityEvent] {
        try db.run("SELECT id, at, turn, kind, data FROM events ORDER BY id DESC LIMIT ?", [.int(Int64(limit))]).compactMap { r in
            guard r.count == 5, let kind = ActivityEvent.Kind(rawValue: r[3]) else { return nil }
            return ActivityEvent(id: Int64(r[0]), at: Date(timeIntervalSince1970: Double(r[1]) ?? 0), turn: Int(r[2]) ?? 0,
                                 kind: kind, data: (try? JSONValue(parsing: r[4])) ?? .null)
        }
    }

    /// Counts for the dashboard since `date`: requests, actions she took, and actions that did not work.
    public func summary(since date: Date) throws -> DaySummary {
        let t = SQLiteDB.Value.double(date.timeIntervalSince1970)
        func n(_ sql: String) throws -> Int { Int(try db.run(sql, [t]).first?.first ?? "") ?? 0 }
        return DaySummary(
            requests: try n("SELECT COUNT(DISTINCT turn) FROM events WHERE at >= ? AND turn > 0"),
            actions: try n("SELECT COUNT(*) FROM events WHERE at >= ? AND kind = 'toolEnd'"),
            failed: try n("SELECT COUNT(*) FROM events WHERE at >= ? AND kind = 'toolEnd' AND json_extract(data, '$.status') = 'failed'"))
    }

    /// Newest first, for people to read: what she did and whether it worked. Never the words of a request, a reply or
    /// an action's details: only the action's name and result, and her own plain notices.
    public func history(limit: Int) throws -> [HistoryRow] {
        var out: [HistoryRow] = []
        var from = Int64.max
        while out.count < limit {
            let rows = try db.run("SELECT id, at, kind, data, turn FROM events WHERE id < ? AND kind IN ('toolEnd', 'notice') ORDER BY id DESC LIMIT 200", [.int(from)])
            if rows.isEmpty { break }
            for r in rows where r.count == 5 {
                from = min(from, Int64(r[0]) ?? from)
                guard let row = HistoryRow.make(id: Int64(r[0]) ?? 0, at: Date(timeIntervalSince1970: Double(r[1]) ?? 0), kind: r[2],
                                                data: (try? JSONValue(parsing: r[3])) ?? .null, turn: Int(r[4]) ?? 0) else { continue }
                out.append(row)
                if out.count == limit { break }
            }
        }
        return out
    }
}

public struct DaySummary: Sendable, Equatable {
    public let requests: Int, actions: Int, failed: Int
}

/// One line of the dashboard's history.
public struct HistoryRow: Sendable, Equatable, Identifiable {
    public enum Result: Sendable, Equatable { case worked, failed, notSure, note }
    public let id: Int64
    public let at: Date
    public let title: String
    public let result: Result
    /// Which request it belonged to (0: nobody asked); the action's raw name; a notice's plain note.
    public let turn: Int
    public let tool: String?
    public let note: String?

    public init(id: Int64, at: Date, title: String, result: Result, turn: Int = 0, tool: String? = nil, note: String? = nil) {
        self.id = id; self.at = at; self.title = title; self.result = result; self.turn = turn; self.tool = tool; self.note = note
    }

    /// nil for anything that is not safe to show.
    static func make(id: Int64, at: Date, kind: String, data: JSONValue, turn: Int = 0) -> HistoryRow? {
        guard case .object(let o) = data else { return nil }
        switch kind {
        case "toolEnd":
            guard let tool = o["tool"]?.stringValue, !tool.isEmpty else { return nil }
            let result: Result = { switch o["status"]?.stringValue { case "ok": .worked; case "failed": .failed; default: .notSure } }()
            let plain = tool.hasPrefix(Connections.prefix) ? "a connected service" : String(tool.map { $0 == "_" ? " " : $0 }.prefix(60))
            return HistoryRow(id: id, at: at, title: "Used \(plain)", result: result, turn: turn, tool: String(tool.prefix(80)))
        case "notice":
            // A notice that carries anything beyond these plain fields (for example heard words) is not shown.
            guard o.keys.allSatisfy({ ["note", "number", "job", "agent", "status"].contains($0) }),
                  let note = o["note"]?.stringValue, !note.isEmpty else { return nil }
            return HistoryRow(id: id, at: at, title: note.prefix(1).uppercased() + String(note.dropFirst().prefix(100)), result: .note, turn: turn, note: String(note.prefix(100)))
        default:
            return nil
        }
    }
}
