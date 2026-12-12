import Foundation
import Testing
@testable import AlmostHumanCore

private let ref = ModelRef("fake:m")!

private final class World: @unchecked Sendable {
    let started = Box<[Int64]>([]), notes = Box<[String]>([]), release = Box(false)
    func world(patience: Duration = .seconds(600)) -> BackgroundAgents.World {
        .init(work: { run, _ in
                  self.started.update { $0.append(run.id) }
                  while !self.release.get(), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
                  return .init(done: true, line: "ok", files: [])
              },
              ready: { true }, poll: .milliseconds(5), changed: { _ in }, finished: { _ in },
              note: { what, _ in self.notes.update { $0.append(what) } }, patience: patience)
    }
}

private func until(_ check: @escaping () async -> Bool) async -> Bool {
    for _ in 0..<600 { if await check() { return true }; try? await Task.sleep(for: .milliseconds(5)) }
    return false
}

private func working(patience: Duration = .seconds(600)) async throws -> (BackgroundAgents, World, Int64) {
    let home = NSTemporaryDirectory() + "questions-" + UUID().uuidString
    try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
    let store = try MemoryStore(url: URL(fileURLWithPath: home + "/memory.sqlite")), w = World()
    await store.heard("research quiet keyboards", turn: 1)
    let agents = BackgroundAgents(store: store, home: PathRules.resolved(home), world: w.world(patience: patience))
    let run = try await agents.start(kind: "researcher", task: "", turn: 1)
    _ = await until { w.started.get() == [run.id] }
    return (agents, w, run.id)
}

private func question(_ agents: BackgroundAgents) async -> BackgroundAgents.Question? {
    _ = await until { await agents.items().first?.question != nil }
    return await agents.items().first?.question
}

@Test(arguments: [true, false]) func theOwnersAnswerReachesTheAgent(yes: Bool) async throws {
    let (agents, w, id) = try await working()
    let asking = Task { await agents.ask(id, "Move a.txt into Old?") }
    let q = try #require(await question(agents))
    #expect(q.text == "Move a.txt into Old?")
    await agents.answer(id, question: q.id, yes: yes)
    #expect(await asking.value == yes)
    #expect(await agents.items().first?.question == nil)
    // The log hears that it was asked and answered, never the words.
    #expect(w.notes.get().suffix(2) == ["asked", yes ? "said yes" : "said no"])
    w.release.update { $0 = true }
}

@Test func aClickMeantForAnEarlierQuestionAnswersNothing() async throws {
    let (agents, w, id) = try await working()
    let first = Task { await agents.ask(id, "one?") }
    let old = try #require(await question(agents))
    await agents.answer(id, question: old.id, yes: false)
    _ = await first.value
    let second = Task { await agents.ask(id, "two?") }
    let new = try #require(await question(agents))
    await agents.answer(id, question: old.id, yes: true)
    #expect(await agents.items().first?.question == new)
    await agents.answer(id, question: new.id, yes: false)
    #expect(await second.value == false)
    w.release.update { $0 = true }
}

@Test func stoppingTheAgentIsANo() async throws {
    let (agents, _, id) = try await working()
    let asking = Task { await agents.ask(id, "Move it?") }
    _ = await question(agents)
    await agents.stop(id)
    #expect(await asking.value == false)
    #expect(await agents.items().first?.question == nil)
}

@Test func aCancelledAskIsANoAndLeavesNoQuestion() async throws {
    let (agents, w, id) = try await working()
    let asking = Task { await agents.ask(id, "Move it?") }
    _ = await question(agents)
    asking.cancel()
    #expect(await asking.value == false)
    #expect(await until { await agents.items().first?.question == nil })
    w.release.update { $0 = true }
}

@Test func noAnswerInTimeIsANo() async throws {
    let (agents, w, id) = try await working(patience: .milliseconds(40))
    #expect(await agents.ask(id, "Move it?") == false)
    #expect(await agents.items().first?.question == nil)
    #expect(w.notes.get().last == "no answer")
    w.release.update { $0 = true }
}

@Test func onlyAWorkingAgentCanAskAndOneThingAtATime() async throws {
    let (agents, w, id) = try await working()
    #expect(await agents.ask(id + 99, "Who am I?") == false)
    let waiting = try await agents.start(kind: "researcher", task: "", turn: 1)
    #expect(await agents.ask(waiting.id, "Not my turn?") == false)
    let first = Task { await agents.ask(id, "one?") }
    let q = try #require(await question(agents))
    #expect(await agents.ask(id, "two?") == false)
    #expect(await agents.items().first?.question == q)
    await agents.answer(id, question: q.id, yes: true)
    #expect(await first.value)
    await agents.stop(nil)
    w.release.update { $0 = true }
}

@Test func theCardThatAsksStaysInTheCorner() {
    func item(_ id: Int64, asking: Bool = false) -> BackgroundAgents.Item {
        var i = BackgroundAgents.Item(run: AgentRun(id: id, kind: "organizer", title: "t", brief: "", folder: "",
                                                    state: asking ? .working : .waiting, line: "", at: Date()), step: "")
        if asking { i.question = .init(id: 1, text: "?") }
        return i
    }
    let all = [item(1, asking: true)] + (2...7).map { item($0) }
    #expect(BackgroundAgents.corner(all, atMost: 4).map(\.id) == [1, 5, 6, 7])
    #expect(BackgroundAgents.corner(Array(all.dropFirst()), atMost: 4).map(\.id) == [4, 5, 6, 7])
}

private struct SlowAnswer: Confirmer {
    func confirm(_ question: String) async -> Bool { try? await Task.sleep(for: .seconds(3)); return true }
}

@Test(arguments: [true, false]) func theWaitForAnAnswerCanBeLeftOutOfTheBudget(counts: Bool) async {
    let asks = ToolSpec(declaration: ToolDeclaration(name: "move", description: "move", parameters: .object([:])),
                        classify: { _ in .outward(.delete, summary: "x") }, run: { _, _ in .ok("moved") })
    let model = ScriptedModel(steps: [[.success(.toolCall(ToolCall(id: "1", name: "move", arguments: .object([:]))))],
                                      [.success(.text("done"))]])
    var limits = LoopLimits(); limits.turnBudget = .seconds(2); limits.answerTimeCounts = counts
    let loop = AgentLoop(router: Router(config: RoutingConfig(main: ref)), client: { _ in model }, registry: ToolRegistry([asks]),
                         gate: { SafetyGate(settings: SafetySettings()) }, confirmer: SlowAnswer(), limits: limits)
    let out = await loop.run(system: "", history: [], user: .user("go"), turn: 0, onEvent: { _ in })
    #expect((out.status == .completed) == !counts)
}

@Test func theWorkersQuestionGoesToWhoeverItWasGiven() async throws {
    let folder = PathRules.resolved(NSTemporaryDirectory()) + "/worker-" + UUID().uuidString
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    let run = AgentRun(id: 1, kind: "researcher", title: "t", brief: "b", folder: folder, state: .working, line: "", at: Date())
    // A stand-in that needs a yes: none of the researcher's real tools does.
    let search = ToolSpec(declaration: ToolDeclaration(name: "web_search", description: "s", parameters: .object([:])),
                          classify: { _ in .outward(.delete, summary: "x") }, run: { _, _ in .ok("found") })
    let model = ScriptedModel(steps: [[.success(.toolCall(ToolCall(id: "1", name: "web_search", arguments: .object([:]))))],
                                      [.success(.text("done"))]])
    let heard = Box<[String]>([])
    let report = await AgentWorker.work(run, router: Router(config: RoutingConfig(main: ref)), client: { _ in model }, tools: [search],
                                        settings: SafetySettings(), system: "", home: folder,
                                        ask: { q in heard.update { $0.append(q) }; return true })
    #expect(heard.get().count == 1 && report.done)
}
