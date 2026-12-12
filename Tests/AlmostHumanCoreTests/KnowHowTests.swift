import Foundation
import Testing
@testable import AlmostHumanCore

private func store() throws -> MemoryStore {
    try MemoryStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("almost-human-how-\(UUID().uuidString)/memory.sqlite"))
}
private func args(_ json: String) -> JSONValue { try! JSONValue(parsing: json) }
/// A turn's messages: each call with whether it worked.
private func turn(_ calls: [(String, String, Bool)]) -> [ChatMessage] {
    var out: [ChatMessage] = [.user("x")]
    for (i, c) in calls.enumerated() {
        out.append(.assistant("", calls: [ToolCall(id: "\(i)", name: c.0, arguments: args(c.1))]))
        out.append(.toolResult(callID: "\(i)", name: c.0, result: c.2 ? .ok("page text: secret words") : .failed("no")))
    }
    return out
}
private let good = turn([("open", #"{"target":"https://www.example.org/weekly?q=springfield+weather"}"#, true),
                         ("operate", #"{"target":"Safari","steps":[{"do":"click_text","text":"Tomorrow"},{"do":"fill","field":"City","text":"Springfield"},{"do":"key","key":"return"}]}"#, true)])
private let words = "show the forecast for the coming days"

@Test func aRecipeKeepsTheOutlineAndNothingTypedOrSearched() throws {
    let r = try #require(KnowHow.recipe(from: good, words: words))
    #expect(r.contains("example.org/weekly") && r.contains("operate Safari") && r.contains("Tomorrow") && r.contains("return"))
    #expect(!r.lowercased().contains("springfield") && !r.contains("?") && !r.contains("secret"))
}

@Test func failedTriesAreLeftOutAndOneCallIsNotARecipe() throws {
    let r = try #require(KnowHow.recipe(from: turn([("inspect", #"{"target":"Mail"}"#, false)]) + good, words: words))
    #expect(!r.contains("inspect"))
    #expect(KnowHow.recipe(from: turn([("open", #"{"target":"Calendar"}"#, true), ("look", "{}", false)]), words: words) == nil)
}

@Test func commandsFilePathsAndTheirOwnWordsStayOut() throws {
    let r = try #require(KnowHow.recipe(from: turn([("run_command", #"{"command":"ls ~/Private"}"#, true), ("open", #"{"target":"~/Documents/taxes.pdf"}"#, true),
        ("operate", #"{"target":"Safari","steps":[{"do":"click_text","text":"coming days"}]}"#, true), ("web_search", #"{"query":"my address"}"#, true)]), words: words))
    #expect(!r.contains("Private") && !r.contains("taxes") && !r.contains("address") && r.contains("<their words>"))
}

@Test(arguments: ["send_message", "memory", "notebook", "notes", "shortcut"])
func someTurnsTeachNothing(_ tool: String) {
    #expect(KnowHow.recipe(from: good + turn([(tool, "{}", true)]), words: words) == nil)
}

/// Three alike requests that worked.
private func learned(_ m: MemoryStore, times: Int = 3) async {
    for (i, w) in ["show the forecast for coming days", "show me the coming days forecast", "forecast for the coming days"].prefix(times).enumerated() {
        await m.heard(w, turn: i + 1)
        await m.finishKnowHow(turn: i + 1, words: w, messages: good, completed: true, asked: false)
    }
}

@Test func aHintComesAfterThreeAndOnlyForAnAlikeRequest() async throws {
    let m = try store()
    await learned(m, times: 2)
    await m.heard("show the forecast for the coming days", turn: 9)
    #expect(await m.knowHowLines(turn: 9).isEmpty)
    await learned(m)
    await m.heard("please show the coming days forecast", turn: 10)
    let line = await m.knowHowLines(turn: 10)
    #expect(line.count == 1 && line[0].hasPrefix("know-how ") && line[0].contains("example.org/weekly"))
    await m.heard("open the calculator app quickly", turn: 11)
    #expect(await m.knowHowLines(turn: 11).isEmpty)
}

@Test func aHintWhoseStepFailsIsDropped() async throws {
    let m = try store()
    await learned(m)
    await m.heard(words, turn: 8)
    #expect(await m.knowHowLines(turn: 8).count == 1)
    await m.finishKnowHow(turn: 8, words: words, messages: good + turn([("operate", #"{"target":"Safari","steps":[]}"#, false)]), completed: true, asked: false)
    await m.heard(words, turn: 9)
    #expect(await m.knowHowLines(turn: 9).isEmpty)
}

@Test func askedUnfinishedPrivateAndMessageTurnsTeachNothing() async throws {
    let m = try store()
    for i in 1...3 { await m.finishKnowHow(turn: i, words: words, messages: good, completed: true, asked: true) }
    for i in 4...6 { await m.finishKnowHow(turn: i, words: words, messages: good, completed: false, asked: false) }
    for i in 7...9 { await m.finishKnowHow(turn: i, words: "my password is test123 show forecast", messages: good, completed: true, asked: false) }
    for i in 10...12 { await m.finishKnowHow(turn: i, words: "message Alex the forecast days", messages: good, completed: true, asked: false) }
    #expect(try await m.knowHow().isEmpty)
}

@Test func theOwnerCanSeeForgetAndStopIt() async throws {
    let m = try store(), t = MemoryTools.make(m), ctx = ToolContext(turn: 20, callID: "c")
    await learned(m)
    #expect(try await t.run(args(#"{"action":"learned_today"}"#), ctx).text.contains("forecast"))
    try await m.setLearning(false)
    await m.heard(words, turn: 21)
    #expect(await m.knowHowLines(turn: 21).isEmpty)
    try await m.setLearning(true)
    #expect(try await t.run(args(#"{"action":"forget","text":"how you show the forecast"}"#), ctx).status == .ok)
    await learned(m)
    #expect(try await m.knowHow().isEmpty)                      // forgotten stays forgotten
    _ = try await m.forgetAll()
    await learned(m)
    #expect(try await m.knowHow().count == 1)
}

@Test func aShortcutTurnGetsNoHint() async throws {
    let m = try store()
    await learned(m)
    await m.heard("when I say forecast coming days, open Calendar", turn: 30)
    try await m.saveShortcut(phrase: "forecast coming days", steps: "open Calendar", turn: 30)
    await m.heard("forecast coming days", turn: 31)
    #expect(await m.knowHowLines(turn: 31).isEmpty)
}

@Test func theLoopSaysWhenItAsked() async {
    let tool = ToolSpec(declaration: ToolDeclaration(name: "wipe", description: "", parameters: .object([:])),
                        classify: { _ in .outward(.delete, summary: "Delete?") }, run: { _, _ in .ok("done") })
    let model = ScriptedModel(steps: [[.success(.toolCall(ToolCall(id: "1", name: "wipe", arguments: .object([:]))))], [.success(.text("done"))]])
    let loop = AgentLoop(router: Router(config: RoutingConfig(main: ModelRef("fake:m")!)), client: { _ in model }, registry: ToolRegistry([tool]),
                         gate: { SafetyGate(settings: SafetySettings()) }, confirmer: FakeConfirmer(answer: true))
    let out = await loop.run(system: "", history: [], user: .user("go"), turn: 1, onEvent: { _ in })
    #expect(out.asked)
}

// Review: "tell me …" is how things are often asked for; it is not a message to someone.
@Test func tellMeLearnsButTellSomeoneDoesNot() async throws {
    let m = try store()
    for i in 1...3 { _ = await m.finishKnowHow(turn: i, words: "tell Alex the coming days forecast", messages: good, completed: true, asked: false) }
    #expect(try await m.knowHow().isEmpty)
    for i in 4...6 { _ = await m.finishKnowHow(turn: i, words: "can you tell me the coming days forecast", messages: good, completed: true, asked: false) }
    #expect(try await m.knowHow().count == 1)
}

// The wordings on the owner's test sheet, and the events the log needs to judge it.
@Test func theTestSheetWordingsMakeOneNote() async throws {
    let m = try store()
    let settings = turn([("open", #"{"target":"System Settings"}"#, true), ("operate", #"{"target":"System Settings","steps":[{"do":"click_text","text":"Battery"}]}"#, true)])
    let said = ["open System Settings and click Battery", "can you open the battery page in System Settings",
                "show me battery in System Settings", "go to System Settings battery"]
    var events: [KnowHowEvent?] = []
    for (i, w) in said.prefix(3).enumerated() {
        await m.heard(w, turn: i + 1)
        events.append(await m.finishKnowHow(turn: i + 1, words: w, messages: settings, completed: true, asked: false))
    }
    #expect(events == [nil, nil, .ready])
    await m.heard(said[3], turn: 4)
    #expect(await m.knowHowLines(turn: 4).count == 1)
    let bad = turn([("operate", "{}", false)])
    #expect(await m.finishKnowHow(turn: 4, words: said[3], messages: bad, completed: true, asked: false) == .dropped)
}

@Test func forgettingAsAWholeSentenceWorks() async throws {
    let m = try store()
    await learned(m)
    #expect(try await m.forgetKnowHow("forget how you show the forecast").count == 1)
    #expect(try await m.knowHow().isEmpty)
}
