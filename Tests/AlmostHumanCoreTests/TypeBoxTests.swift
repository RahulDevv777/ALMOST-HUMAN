import Foundation
import Testing
@testable import AlmostHumanCore

private func store() throws -> MemoryStore {
    try MemoryStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("almost-human-typebox-\(UUID().uuidString)/memory.sqlite"))
}
private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func args(_ s: String) -> JSONValue { try! JSONValue(parsing: s) }

@Test func whatTheOwnerTypesCountsAsTheirWords() async throws {
    let m = try store()
    await m.heard("keep an eye on my mail from my friend and call me", turn: 1)
    let tool = TypeBoxTool.make(m, ask: { _ in .typed("  friend.a12b@example.com ") })
    let r = try await tool.run(args(#"{"question":"Type the email address to watch"}"#), ToolContext(turn: 1, callID: "c"))
    #expect(r.status == .ok && r.text.contains("«friend.a12b@example.com»"))
    let w = try await m.addWatch(kind: .mail, what: "mail from my friend", target: "friend.a12b@example.com", question: "", followUp: "", repeats: true, turn: 1, now: t0)
    #expect(w.target == "friend.a12b@example.com")
    #expect(await m.recentWords(1).hasPrefix("keep an eye on my mail from my friend and call me"))
}

@Test func cancelledOrNoScreenIsSaidPlainly() async throws {
    let m = try store()
    let cancel = try await TypeBoxTool.make(m, ask: { _ in .cancelled }).run(args(#"{"question":"Type it"}"#), ToolContext(turn: 1, callID: "c"))
    #expect(cancel.status == .failed && cancel.text.contains("didn't type"))
    let phone = try await TypeBoxTool.make(m, ask: { _ in .noScreen }).run(args(#"{"question":"Type it"}"#), ToolContext(turn: 1, callID: "c"))
    #expect(phone.status == .failed && phone.text.contains("spell"))
    let empty = try await TypeBoxTool.make(m, ask: { _ in .typed("   ") }).run(args(#"{"question":"Type it"}"#), ToolContext(turn: 1, callID: "c"))
    #expect(empty.status == .failed)
}
