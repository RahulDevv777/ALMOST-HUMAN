import Foundation
import Testing
@testable import AlmostHumanCore

private let ref = ModelRef("fake:m")!
private var fm: FileManager { .default }

private func home() -> String {
    let d = NSTemporaryDirectory() + "organize-" + UUID().uuidString
    try! fm.createDirectory(atPath: d + "/Desktop/Test copies", withIntermediateDirectories: true)
    return PathRules.resolved(d)
}

@discardableResult
private func file(_ path: String, _ text: String = "x") -> String {
    try! fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try! text.write(toFile: path, atomically: true, encoding: .utf8)
    return path
}

private func moves(_ list: [(String, String)]) -> JSONValue {
    .object(["moves": .array(list.map { .object(["file": .string($0.0), "into": .string($0.1)]) })])
}

private struct Kit {
    let home: String, folder: String, record: String, look: ToolSpec, move: ToolSpec, moved: Box<Int>
    init() {
        home = AlmostHumanCoreTests.home()
        folder = home + "/Desktop/Test copies"
        record = home + "/MOVES.md"
        let count = Box(0)
        moved = count
        let t = Organizer.tools(folder: folder, record: record, home: home, moved: { n in count.update { $0 += n } })
        look = t.first { $0.name == "look_folder" }!
        move = t.first { $0.name == "move_files" }!
    }
}

private let ctx = ToolContext(turn: 0, callID: "c")

// MARK: which folder

@Test func theFolderMustBeOneTheOwnerNamed() throws {
    let h = home()
    let words = "have an agent organize my test copies folder"
    for asked in ["Test copies", "Desktop/Test copies", "~/Desktop/Test copies", h + "/Desktop/Test copies"] {
        #expect(try Organizer.folder(asked, words: words, home: h) == h + "/Desktop/Test copies")
    }
    file(h + "/Desktop/Taxes/a.txt")
    #expect(throws: AgentRefused.self) { try Organizer.folder("Desktop/Taxes", words: words, home: h) }
    #expect(throws: AgentRefused.self) { try Organizer.folder("Test copies nowhere", words: words, home: h) }
}

@Test(arguments: ["~", "/", "Library/Test", ".hidden", "Documents/Almost Human Agents", "Documents/Almost Human Notes", "Test.app", "Linked", "/tmp"])
func someFoldersAreNeverTidied(asked: String) throws {
    let h = home()
    for d in ["Library/Test", ".hidden", "Documents/Almost Human Agents", "Documents/Almost Human Notes", "Test.app", "Code/Test/.git", "Code/Test/src"] {
        try fm.createDirectory(atPath: h + "/" + d, withIntermediateDirectories: true)
    }
    try fm.createSymbolicLink(atPath: h + "/Linked", withDestinationPath: h + "/Desktop/Test copies")
    let words = "organize test library hidden documents almost human agents notes app code linked tmp"
    #expect(throws: AgentRefused.self) { try Organizer.folder(asked, words: words, home: h) }
}

// MARK: looking

@Test func itSeesOnlyPlainFilesAndTheFoldersThere() async throws {
    let k = Kit()
    file(k.folder + "/beach.jpg"); file(k.folder + "/.hidden"); file(k.folder + "/id_rsa"); file(k.folder + "/film.crdownload")
    file(k.folder + "/Old/inside.txt", "SECRET WORDS")
    try fm.createSymbolicLink(atPath: k.folder + "/link.txt", withDestinationPath: k.home + "/MOVES.md")
    let seen = try await k.look.run(.object([:]), ctx).text
    #expect(seen.contains("beach.jpg") && seen.contains("Old"))
    for no in [".hidden", "id_rsa", "crdownload", "link.txt", "inside.txt", "SECRET WORDS"] { #expect(!seen.contains(no)) }
}

// MARK: moving

@Test func movesHappenWithoutAQuestion() {
    // Owner, 2026-12-15: tidying asked again and again. Only deleting and sending ask; a move deletes and writes over nothing.
    let k = Kit()
    file(k.folder + "/beach.jpg"); file(k.folder + "/bill.pdf")
    #expect(k.move.classify(moves([("beach.jpg", "Photos"), ("bill.pdf", "Bills")])) == .act)
}

@Test func aProjectFolderTheOwnerNamesIsTidiedButOnlyItsLoosePicturesAndDocumentsMove() async throws {
    let h = home()
    for f in ["README.md", "package.json", "main.py", "notes.txt", "screenshot.png", "brief.pdf"] { file(h + "/Desktop/Shop App /" + f) }
    file(h + "/Desktop/Shop App /.git/HEAD")
    // Named without the space its real name ends in, as anyone would say it.
    let folder = try Organizer.folder("Shop App", words: "tidy my shop app folder on the desktop", home: h)
    #expect(folder == h + "/Desktop/Shop App ")
    let tools = Organizer.tools(folder: folder, record: h + "/MOVES.md", home: h)
    let seen = try await tools[0].run(.object([:]), ctx).text
    #expect(seen.contains("screenshot.png") && seen.contains("brief.pdf"))
    for kept in ["README.md", "package.json", "main.py", "notes.txt"] { #expect(!seen.contains(kept), "\(kept)") }
    #expect(tools[1].classify(moves([("main.py", "Code")])).isBlocked)
    #expect(tools[1].classify(moves([("screenshot.png", "Pictures")])) == .act)
}

@Test(arguments: [("missing.txt", "A"), ("a.txt", ".."), ("a.txt", "A/B"), ("a.txt", ".hid"), ("a.txt", ""), ("../out.txt", "A"),
                  ("Sub", "A"), ("link.txt", "A"), ("a.txt", "Linked"), ("a.txt", "Taken"), ("a.txt", "x.app"),
                  ("a.txt", "Repo"), ("sneaky\u{202E}gpj.txt", "A"), ("a.txt", "A\nB"), ("a.txt", "afile")])
func aBadMoveIsRefusedBeforeAnythingIsAsked(file name: String, into: String) throws {
    let k = Kit()
    file(k.folder + "/a.txt"); file(k.home + "/Desktop/out.txt"); file(k.folder + "/Sub/x"); file(k.folder + "/Taken/a.txt")
    file(k.folder + "/Repo/.git/x"); file(k.folder + "/sneaky\u{202E}gpj.txt"); file(k.folder + "/afile")
    try fm.createSymbolicLink(atPath: k.folder + "/link.txt", withDestinationPath: k.folder + "/a.txt")
    try fm.createSymbolicLink(atPath: k.folder + "/Linked", withDestinationPath: k.home + "/Desktop")
    #expect(k.move.classify(moves([(name, into)])).isBlocked)
}

@Test func aBatchTooBigOrRepeatingItselfIsRefused() {
    let k = Kit()
    for i in 0..<21 { file(k.folder + "/\(i).txt") }
    #expect(k.move.classify(moves((0..<21).map { ("\($0).txt", "A") })).isBlocked)
    #expect(!k.move.classify(moves((0..<20).map { ("\($0).txt", "A") })).isBlocked)
    #expect(k.move.classify(moves([("1.txt", "A"), ("1.txt", "B")])).isBlocked)
    #expect(k.move.classify(moves([])).isBlocked)
}

@Test func itMovesAndWritesDownWhatWentWhere() async throws {
    let k = Kit()
    file(k.folder + "/beach.jpg", "sand")
    let r = try await k.move.run(moves([("beach.jpg", "Photos")]), ctx)
    #expect(r.status == .ok && k.moved.get() == 1)
    #expect(try String(contentsOfFile: k.folder + "/Photos/beach.jpg", encoding: .utf8) == "sand")
    #expect(!fm.fileExists(atPath: k.folder + "/beach.jpg"))
    #expect(try String(contentsOfFile: k.record, encoding: .utf8).contains("beach.jpg → Photos/beach.jpg"))
}

@Test func aFileThatAppearedMeanwhileIsNeverWrittenOver() async throws {
    let k = Kit()
    file(k.folder + "/a.txt", "new")
    #expect(!k.move.classify(moves([("a.txt", "Old")])).isBlocked)
    file(k.folder + "/Old/a.txt", "keep me")
    #expect(try await k.move.run(moves([("a.txt", "Old")]), ctx).status == .failed)
    #expect(try String(contentsOfFile: k.folder + "/Old/a.txt", encoding: .utf8) == "keep me")
    #expect(fm.fileExists(atPath: k.folder + "/a.txt") && k.moved.get() == 0)
}

// MARK: the whole run

private func run(yes: Bool, settings: SafetySettings = SafetySettings()) async -> (AgentWorker.Report, [String], Kit, ScriptedModel) {
    let k = Kit()
    file(k.folder + "/beach.jpg")
    let own = k.home + "/Documents/Almost Human Agents/1 tidy"
    try! fm.createDirectory(atPath: own, withIntermediateDirectories: true)
    var r = AgentRun(id: 1, kind: "organizer", title: "tidy", brief: "b", folder: own, state: .working, line: "", at: Date())
    r.target = k.folder
    let model = ScriptedModel(steps: [[.success(.toolCall(ToolCall(id: "1", name: "look_folder", arguments: .object([:]))))],
                                      [.success(.toolCall(ToolCall(id: "2", name: "move_files", arguments: moves([("beach.jpg", "Photos")]))))],
                                      [.success(.text("All tidied, everything moved."))]])
    let asked = Box<[String]>([])
    let report = await AgentWorker.work(r, router: Router(config: RoutingConfig(main: ref)), client: { _ in model }, tools: [],
                                        settings: settings, system: "", home: k.home, ask: { q in asked.update { $0.append(q) }; return yes })
    return (report, asked.get(), k, model)
}

@Test func itMovesWithoutAskingAndSaysHowMany() async {
    let (report, asked, k, model) = await run(yes: false)
    #expect(asked.isEmpty && report.done)
    #expect(report.line == "Moved 1 file in Test copies. The list of moves is in its folder.")
    #expect(fm.fileExists(atPath: k.folder + "/Photos/beach.jpg"))
    // No web, no reading, no writing: only looking and moving.
    #expect(Set(model.requests[0].tools.map(\.name)) == ["look_folder", "move_files"])
}

// MARK: starting one

@Test func theToolStartsAnOrganizerOnlyForAFolderTheOwnerNamed() async throws {
    let h = home()
    file(h + "/Desktop/Taxes/a.txt")
    let store = try MemoryStore(url: URL(fileURLWithPath: h + "/memory.sqlite"))
    await store.heard("have an agent organize my test copies folder", turn: 1)
    let seen = Box<[AgentRun]>([])
    let agents = BackgroundAgents(store: store, home: h, world: .init(
        work: { run, _ in seen.update { $0.append(run) }; return .init(done: true, line: "ok", files: []) },
        ready: { true }, changed: { _ in }, finished: { _ in }, note: { _, _ in }))
    let tool = AgentTool.make(agents)
    func start(_ folder: String?) async throws -> ToolResult {
        var a: [String: JSONValue] = ["action": .string("start"), "kind": .string("organizer")]
        if let folder { a["folder"] = .string(folder) }
        return try await tool.run(.object(a), ToolContext(turn: 1, callID: "c"))
    }
    #expect(try await start(nil).status == .failed)
    #expect(try await start("Desktop/Taxes").status == .failed)
    let ok = try await start("Test copies")
    #expect(ok.status == .ok && ok.text.contains("organizer"))
    for _ in 0..<400 where seen.get().isEmpty { try await Task.sleep(for: .milliseconds(5)) }
    #expect(seen.get().first?.kind == "organizer" && seen.get().first?.target == h + "/Desktop/Test copies")
}

@Test func theOrganizersNewsIsNotCalledWebFindings() {
    var news = AgentNews()
    news.add(AgentRun(id: 3, kind: "organizer", title: "t", brief: "", folder: "", state: .done,
                      line: "Moved 2 files in Test copies. The list of moves is in its folder.", at: Date()))
    #expect(news.next?.line == "Your organizer, number 3: Moved 2 files in Test copies. The list of moves is in its folder.")
    #expect(news.next?.note.contains("web") == false)
}

@Test func theLogGetsTheKindOfRefusalAndNeverAName() {
    let k = Kit(), codes = Box<[String]>([])
    let move = Organizer.tools(folder: k.folder, record: k.record, home: k.home, refused: { c in codes.update { $0.append(c) } }).last!
    file(k.folder + "/diary.txt")
    _ = move.classify(moves([("missing-diary.txt", "A")]))
    _ = move.classify(moves([("diary.txt", "A"), ("diary.txt", "B")]))
    #expect(codes.get() == ["not movable", "listed twice"])
}

// BUG-50: the Mac finds a folder whatever the capitals, so they are no reason to refuse it.
@Test(arguments: ["test copies", "Desktop/TEST COPIES", "~/desktop/Test Copies"])
func otherCapitalsAreTheSameFolder(asked: String) throws {
    let h = home()
    #expect(try Organizer.folder(asked, words: "organize my test copies folder", home: h) == h + "/Desktop/Test copies")
}
