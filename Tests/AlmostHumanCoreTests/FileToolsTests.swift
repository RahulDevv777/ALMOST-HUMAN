import Foundation
import Testing
@testable import AlmostHumanCore

@Test func readFileBlocksSecretsAndReadsText() async throws {
    let tools = FileTools.make(home: NSHomeDirectory())
    let read = try #require(tools.first { $0.name == "read_file" })
    #expect(read.classify(.object(["path": .string("~/.ssh/id_rsa")])).isBlocked)
    let f = FileManager.default.temporaryDirectory.appendingPathComponent("almost-human-\(UUID()).txt")
    defer { try? FileManager.default.removeItem(at: f) }
    try "hello".write(to: f, atomically: true, encoding: .utf8)
    #expect(read.classify(.object(["path": .string(f.path)])) == .observe)
    #expect(try await read.run(.object(["path": .string(f.path)]), ToolContext(turn: 1, callID: "c")) == .ok("hello"))
}

@Test func readFileRejectsBinary() async throws {
    let read = try #require(FileTools.make(home: NSHomeDirectory()).first { $0.name == "read_file" })
    let f = FileManager.default.temporaryDirectory.appendingPathComponent("almost-human-\(UUID()).bin")
    defer { try? FileManager.default.removeItem(at: f) }
    try Data([0xFF, 0xFE, 0x00, 0xC3]).write(to: f)
    #expect(try await read.run(.object(["path": .string(f.path)]), ToolContext(turn: 1, callID: "c")) == .failed("That isn't a text file."))
}

@Test func listFilesMarksFolders() async throws {
    let list = try #require(FileTools.make(home: NSHomeDirectory()).first { $0.name == "list_files" })
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("almost-human-\(UUID())")
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("sub"), withIntermediateDirectories: true)
    try "x".write(to: dir.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
    #expect(try await list.run(.object(["dir": .string(dir.path)]), ToolContext(turn: 1, callID: "c")) == .ok("b.txt\nsub/"))
}

// MARK: M3 — write, search, trash

private func tmpDir() throws -> URL {
    let d = URL(fileURLWithPath: PathRules.resolved(FileManager.default.temporaryDirectory.path)).appendingPathComponent("almost-human-\(UUID())")
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}
private func fileTool(_ n: String) -> ToolSpec { FileTools.make(home: NSHomeDirectory()).first { $0.name == n }! }
private let ctx = ToolContext(turn: 1, callID: "c")

@Test func writeNewFileRuns() async throws {
    let d = try tmpDir(); defer { try? FileManager.default.removeItem(at: d) }
    let p = d.appendingPathComponent("new/notes.txt").path
    let a: JSONValue = .object(["path": .string(p), "text": .string("milk")])
    #expect(fileTool("write_file").classify(a) == .act)
    #expect(try await fileTool("write_file").run(a, ctx).status == .ok)
    #expect(try String(contentsOfFile: p, encoding: .utf8) == "milk")
}

// Owner, 2026-12-15 (changed from "overwrite asks"): writing over a file is done without asking.
@Test func overwriteAndAppendDontAsk() async throws {
    let d = try tmpDir(); defer { try? FileManager.default.removeItem(at: d) }
    let p = d.appendingPathComponent("a.txt").path
    try "one".write(toFile: p, atomically: true, encoding: .utf8)
    #expect(fileTool("write_file").classify(.object(["path": .string(p), "text": .string("x")])) == .act)
    let app: JSONValue = .object(["path": .string(p), "text": .string(" two"), "append": .bool(true)])
    #expect(fileTool("write_file").classify(app) == .act)
    _ = try await fileTool("write_file").run(app, ctx)
    #expect(try String(contentsOfFile: p, encoding: .utf8) == "one two")
    #expect(fileTool("write_file").classify(.object(["path": .string("~/.zshrc"), "text": .string("x")])).isBlocked)
}

@Test func searchFindsByNameAndText() async throws {
    let d = try tmpDir(); defer { try? FileManager.default.removeItem(at: d) }
    try FileManager.default.createDirectory(at: d.appendingPathComponent("sub"), withIntermediateDirectories: true)
    try "the invoice total".write(to: d.appendingPathComponent("sub/march.txt"), atomically: true, encoding: .utf8)
    try "nothing".write(to: d.appendingPathComponent("Invoice-April.txt"), atomically: true, encoding: .utf8)
    let s = fileTool("search_files")
    let byName = try await s.run(.object(["folder": .string(d.path), "name": .string("invoice")]), ctx).text
    #expect(byName.contains("Invoice-April.txt") && !byName.contains("march.txt"))
    let byText = try await s.run(.object(["folder": .string(d.path), "contains": .string("INVOICE")]), ctx).text
    #expect(byText.contains("march.txt"))
}

@Test func searchSkipsSecretsAndHidden() async throws {
    let d = try tmpDir(); defer { try? FileManager.default.removeItem(at: d) }
    try FileManager.default.createDirectory(at: d.appendingPathComponent(".hidden"), withIntermediateDirectories: true)
    try "k".write(to: d.appendingPathComponent(".hidden/key-notes.txt"), atomically: true, encoding: .utf8)
    try "k".write(to: d.appendingPathComponent("google-backup-codes.txt"), atomically: true, encoding: .utf8)
    let out = try await fileTool("search_files").run(.object(["folder": .string(d.path), "name": .string("t")]), ctx).text
    #expect(!out.contains("key-notes") && !out.contains("backup-codes"))
}

@Test func trashAsks() {
    if case .outward(.delete, _) = fileTool("trash").classify(.object(["path": .string("~/Desktop/old.txt")])) {} else { Issue.record("trash should ask") }
    #expect(fileTool("trash").classify(.object(["path": .string("~/.ssh/id_rsa")])).isBlocked)
}

@Test func hardLinkedFilesAskBeforeAnyWrite() async throws {
    let d = try tmpDir(); defer { try? FileManager.default.removeItem(at: d) }
    let real = d.appendingPathComponent("real.txt"), link = d.appendingPathComponent("link.txt")
    try "x".write(to: real, atomically: true, encoding: .utf8)
    try FileManager.default.linkItem(at: real, to: link)
    let a: JSONValue = .object(["path": .string(link.path), "text": .string("y"), "append": .bool(true)])
    if case .outward(.overwrite, _) = fileTool("write_file").classify(a) {} else { Issue.record("hard link should ask") }
}

@Test func trashSummaryShowsTheRealPlace() {
    guard case .outward(_, let s) = fileTool("trash").classify(.object(["path": .string("~/Desktop/../Documents")])) else { Issue.record("should ask"); return }
    #expect(s.contains("Documents") && !s.contains(".."))
}

// Owner report (BUGS #24): "~/Desktop/Project Alpha " (name ends in a space) couldn't be opened.
@Test func namesEndingInASpaceOpen() async throws {
    let d = try tmpDir(); defer { try? FileManager.default.removeItem(at: d) }
    let odd = d.appendingPathComponent("Project Alpha ")
    try FileManager.default.createDirectory(at: odd, withIntermediateDirectories: true)
    try "x".write(to: odd.appendingPathComponent("plan.txt"), atomically: true, encoding: .utf8)
    let out = try await fileTool("list_files").run(.object(["dir": .string(odd.path)]), ctx)
    #expect(out == .ok("plan.txt"))
    // The model may also drop the space: still found.
    let out2 = try await fileTool("list_files").run(.object(["dir": .string(d.path + "/Project Alpha")]), ctx)
    #expect(out2 == .ok("plan.txt"))
}

@Test func wholeHomeCanBeSearched() {
    #expect(fileTool("search_files").classify(.object(["folder": .string("~"), "name": .string("invoice")])) == .observe)
    #expect(fileTool("search_files").classify(.object(["folder": .string("/")])).isBlocked)
}

// Review M5: a search that stops early says so instead of "nothing matched".
@Test func searchSaysWhenItStoppedEarly() {
    let d = FileTools.searchSummary(hits: [], root: "/Users/x", stoppedEarly: true)
    #expect(d.contains("stopped") && !d.hasPrefix("Nothing matched"))
}
