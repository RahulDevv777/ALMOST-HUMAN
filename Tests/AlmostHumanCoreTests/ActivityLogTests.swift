import Foundation
import Testing
@testable import AlmostHumanCore

@Test func recordsNewestFirstAndRedacts() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("act-\(UUID()).sqlite")
    defer { try? FileManager.default.removeItem(at: url) }
    let log = try ActivityLog(url: url)
    try await log.record(.init(at: Date(timeIntervalSince1970: 1), turn: 1, kind: .toolStart,
                               data: .object(["tool": .string("operate"), "text": .string("my secret reply")])))
    try await log.record(.init(at: Date(timeIntervalSince1970: 2), turn: 1, kind: .notice,
                               data: .object(["note": .string("key AIzaSyA1234567890abcdefghijk used")])))
    let r = try await log.recent(limit: 10)
    #expect(r.map(\.kind) == [.notice, .toolStart])
    #expect(r[1].data["text"] == .string("[15 chars]"))
    #expect(r[1].data["tool"] == .string("operate"))
    #expect(r[0].data["note"] == .string("key [redacted] used"))
}

@Test func reopensExistingLog() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("act-\(UUID()).sqlite")
    defer { try? FileManager.default.removeItem(at: url) }
    try await ActivityLog(url: url).record(.init(at: Date(), turn: 3, kind: .heard, data: .object([:])))
    #expect(try await ActivityLog(url: url).recent(limit: 5).first?.turn == 3)
}

@Test func theDashboardCountsTheDay() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("act-\(UUID()).sqlite")
    defer { try? FileManager.default.removeItem(at: url) }
    let log = try ActivityLog(url: url)
    let now = Date()
    func tool(_ turn: Int, _ status: String, at: Date = now) async throws {
        try await log.record(.init(at: at, turn: turn, kind: .toolEnd, data: .object(["tool": .string("open_app"), "status": .string(status)])))
    }
    try await tool(1, "ok"); try await tool(1, "failed"); try await tool(2, "ok")
    try await tool(9, "ok", at: now.addingTimeInterval(-3 * 86_400))
    let s = try await log.summary(since: now.addingTimeInterval(-3600))
    #expect(s == DaySummary(requests: 2, actions: 3, failed: 1))
    #expect(try await ActivityLog(url: url).summary(since: now.addingTimeInterval(1)) == DaySummary(requests: 0, actions: 0, failed: 0))
}

@Test func theHistoryShowsOnlyWhatIsSafeToRead() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("act-\(UUID()).sqlite")
    defer { try? FileManager.default.removeItem(at: url) }
    let log = try ActivityLog(url: url)
    func add(_ kind: ActivityEvent.Kind, _ data: [String: JSONValue], _ t: Double) async throws {
        try await log.record(.init(at: Date(timeIntervalSince1970: t), turn: 1, kind: kind, data: .object(data)))
    }
    try await add(.heard, ["text": .string("private words")], 1)
    try await add(.toolStart, ["tool": .string("open_app"), "args": .object(["name": .string("secret")])], 2)
    try await add(.toolEnd, ["tool": .string("open_app"), "status": .string("ok")], 3)
    try await add(.toolEnd, ["tool": .string("connected_airtable_list_bases"), "status": .string("failed")], 4)
    try await add(.notice, ["note": .string("helper heard, temporary"), "heard": .string("my private words")], 5)
    try await add(.notice, ["note": .string("agent started"), "agent": .number(3)], 6)
    try await add(.reply, ["text": .string("private reply")], 7)
    let rows = try await log.history(limit: 10)
    #expect(rows.map(\.title) == ["Agent started", "Used a connected service", "Used open app"])
    #expect(rows.map(\.result) == [.note, .failed, .worked])
    #expect(!rows.map(\.title).joined().contains("private") && !rows.map(\.title).joined().contains("secret"))
    #expect(try await log.history(limit: 2).count == 2)
}
