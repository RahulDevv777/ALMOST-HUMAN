import Foundation
import Testing
@testable import AlmostHumanCore

private let ref = ModelRef("fake:m")!

/// Yields its events, then waits before finishing, so a test can cancel mid-stream.
final class SlowModel: ModelClient, @unchecked Sendable {
    let providerID = "fake"
    let events: [ModelEvent]
    init(_ events: [ModelEvent]) { self.events = events }
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        let list = events
        return AsyncThrowingStream { c in
            let t = Task {
                list.forEach { c.yield($0) }
                try? await Task.sleep(for: .milliseconds(400))
                c.finish()
            }
            c.onTermination = { _ in t.cancel() }
        }
    }
}

private func makeLoop(_ client: ModelClient, tools: [ToolSpec]) -> AgentLoop {
    AgentLoop(router: Router(config: RoutingConfig(main: ref)), client: { _ in client }, registry: ToolRegistry(tools),
              gate: { SafetyGate(settings: SafetySettings()) }, confirmer: FakeConfirmer(answer: true))
}

private func everyCallAnswered(_ messages: [ChatMessage]) -> Bool {
    let asked = Set(messages.flatMap { $0.toolCalls.map(\.id) })
    let answered = Set(messages.compactMap(\.toolCallID))
    return asked == answered
}

private func echo(ran: Box<[String]>? = nil, sleep: Duration = .zero) -> ToolSpec {
    ToolSpec(declaration: ToolDeclaration(name: "echo", description: "e", parameters: .object(["v": .string()])),
             classify: { _ in .act },
             run: { _, _ in ran?.update { $0.append("echo") }; if sleep > .zero { try await Task.sleep(for: sleep) }; return .ok("x") })
}

@Test func stoppedTurnStillAnswersEveryCall() async {
    let steps: [[Result<ModelEvent, ProviderError>]] = (0..<6).map { [.success(.toolCall(ToolCall(id: "c\($0)", name: "echo", arguments: .object(["v": .string("x")]))))] }
    let m = ScriptedModel(steps: steps)
    let out = await makeLoop(m, tools: [echo()]).run(system: "", history: [], user: .user("go"), turn: 1) { _ in }
    #expect(out.status == .stopped("I was going round in circles, so I stopped."))
    #expect(everyCallAnswered(out.messages))
}

@Test func cancelMidStreamRunsNoTools() async {
    let ran = Box<[String]>([])
    let model = SlowModel([.toolCall(ToolCall(id: "c1", name: "echo", arguments: .object([:])))])
    let l = makeLoop(model, tools: [echo(ran: ran)])
    let task = Task { await l.run(system: "", history: [], user: .user("go"), turn: 1) { _ in } }
    try? await Task.sleep(for: .milliseconds(100))
    task.cancel()
    let out = await task.value
    #expect(out.status == .stopped("Stopped."))
    #expect(ran.get().isEmpty)
    #expect(everyCallAnswered(out.messages))
}

@Test func cancelDuringToolReturnsQuickly() async {
    let m = ScriptedModel(steps: [[.success(.toolCall(ToolCall(id: "c1", name: "echo", arguments: .object([:]))))]])
    let l = makeLoop(m, tools: [echo(sleep: .seconds(5))])
    let start = ContinuousClock.now
    let task = Task { await l.run(system: "", history: [], user: .user("go"), turn: 1) { _ in } }
    try? await Task.sleep(for: .milliseconds(100))
    task.cancel()
    let out = await task.value
    #expect(ContinuousClock.now - start < .seconds(1))
    #expect(out.status == .stopped("Stopped."))
}

@Test func openAIImagesComeAfterAllToolMessages() throws {
    let c = OpenAICompatibleClient(providerID: "p", baseURL: URL(string: "https://x.test/v1")!, apiKey: nil, transport: FakeTransport())
    let calls = [ToolCall(id: "a", name: "look", arguments: .object([:])), ToolCall(id: "b", name: "echo", arguments: .object([:]))]
    let shot = ToolResult(status: .ok, text: "screen", images: [ImageData(mimeType: "image/png", data: Data([1]))])
    let r = ModelRequest(model: "m", system: "", messages: [
        .user("go"), .assistant("", calls: calls),
        .toolResult(callID: "a", name: "look", result: shot), .toolResult(callID: "b", name: "echo", result: .ok("x")),
    ], tools: [])
    let body = try JSONValue(parsing: String(decoding: c.makeRequest(r).httpBody!, as: UTF8.self))
    let roles = body["messages"]?.arrayValue?.compactMap { $0["role"]?.stringValue }
    #expect(roles == ["user", "assistant", "tool", "tool", "user"])
}

@Test func invalidArgumentsAreNotResent() throws {
    let c = OpenAICompatibleClient(providerID: "p", baseURL: URL(string: "https://x.test/v1")!, apiKey: nil, transport: FakeTransport())
    let bad = ToolCall(id: "a", name: "look", arguments: .string("{bad"), meta: ["invalidArguments": .bool(true)])
    let r = ModelRequest(model: "m", system: "", messages: [.assistant("", calls: [bad])], tools: [])
    let body = try JSONValue(parsing: String(decoding: c.makeRequest(r).httpBody!, as: UTF8.self))
    #expect(body["messages"]?[0]?["tool_calls"]?[0]?["function"]?["arguments"] == .string("{}"))
}

@Test func rateLimitAfterTextCoolsDown() async {
    let a = ModelRef("a:m")!, b = ModelRef("b:m")!
    let ma = ScriptedModel(id: "a", steps: [[.success(.text("Sure, ")), .failure(.rateLimited(retryAfter: 20))]])
    let router = Router(config: RoutingConfig(main: a, fallbacks: [b]))
    let l = AgentLoop(router: router, client: { $0 == a ? ma : ScriptedModel(steps: []) }, registry: ToolRegistry([]),
                      gate: { SafetyGate(settings: SafetySettings()) }, confirmer: FakeConfirmer(answer: true))
    _ = await l.run(system: "", history: [], user: .user("go"), turn: 1) { _ in }
    #expect(await router.candidates(for: .main).first == b)
}

@Test func geminiEmptySafetyAnswerFails() async {
    let t = FakeTransport(lines: [#"data: {"candidates":[{"finishReason":"SAFETY"}]}"#])
    var thrown: Error?
    do { for try await _ in GeminiClient(apiKey: "k", transport: t).stream(ModelRequest(model: "g", system: "", messages: [.user("x")], tools: [])) {} }
    catch { thrown = error }
    #expect(thrown as? ProviderError == .badRequest("Gemini declined to answer (SAFETY)."))
}

@Test func resolvedPathIsTheRealOne() throws {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let base = URL(fileURLWithPath: home).appendingPathComponent("AssistantTest-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: base) }
    let real = base.appendingPathComponent("real"); try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
    let link = base.appendingPathComponent("link"); try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
    #expect(PathRules.check(link.path, mode: .read, home: home).resolved == PathRules.resolved(real.path))
}

/// Answers yes, but only after a while.
final class SlowYes: Confirmer, @unchecked Sendable {
    func confirm(_ question: String) async -> Bool { try? await Task.sleep(for: .milliseconds(300)); return true }
}

@Test func cancelDuringConfirmationRunsNothing() async {
    let ran = Box<[String]>([])
    let m = ScriptedModel(steps: [[.success(.toolCall(ToolCall(id: "c1", name: "send", arguments: .object([:]))))]])
    let send = ToolSpec(declaration: ToolDeclaration(name: "send", description: "s", parameters: .object([:])),
                        classify: { _ in .outward(.sendMessage, summary: "Send?") }, run: { _, _ in ran.update { $0.append("send") }; return .ok("sent") })
    let l = AgentLoop(router: Router(config: RoutingConfig(main: ModelRef("fake:m")!)), client: { _ in m }, registry: ToolRegistry([send]),
                      gate: { SafetyGate(settings: SafetySettings()) }, confirmer: SlowYes())
    let task = Task { await l.run(system: "", history: [], user: .user("go"), turn: 1) { _ in } }
    try? await Task.sleep(for: .milliseconds(100))
    task.cancel()
    let out = await task.value
    try? await Task.sleep(for: .milliseconds(300))
    #expect(ran.get().isEmpty)
    #expect(out.status == .stopped("Stopped."))
}
