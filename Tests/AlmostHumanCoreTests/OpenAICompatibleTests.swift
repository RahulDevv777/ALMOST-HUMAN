import Foundation
import Testing
@testable import AlmostHumanCore

private let base = URL(string: "https://x.test/v1")!

private func collect(_ c: ModelClient, _ r: ModelRequest) async throws -> [ModelEvent] {
    var out: [ModelEvent] = []
    for try await e in c.stream(r) { out.append(e) }
    return out
}

@Test func requestCarriesImagesAndToolHistory() throws {
    let c = OpenAICompatibleClient(providerID: "nvidia", baseURL: base, apiKey: "k", transport: FakeTransport())
    var r = ModelRequest(model: "m", system: "sys", messages: [.user("hi", images: [ImageData(mimeType: "image/png", data: Data([1, 2, 3]))])], tools: [])
    r.messages.append(.assistant("", calls: [ToolCall(id: "c1", name: "look", arguments: .object([:]))]))
    r.messages.append(.toolResult(callID: "c1", name: "look", result: .ok("done")))
    let req = try c.makeRequest(r)
    let body = try JSONValue(parsing: String(decoding: req.httpBody!, as: UTF8.self))
    #expect(req.url?.absoluteString == "https://x.test/v1/chat/completions")
    #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer k")
    #expect(body["messages"]?[0]?["role"] == .string("system"))
    #expect(body["messages"]?[1]?["content"]?[1]?["image_url"]?["url"] == .string("data:image/png;base64,AQID"))
    #expect(body["messages"]?[2]?["tool_calls"]?[0]?["function"]?["arguments"] == .string("{}"))
    #expect(body["messages"]?[3]?["tool_call_id"] == .string("c1"))
    #expect(body["tools"] == nil)
}

@Test func toolsAreDeclared() throws {
    let c = OpenAICompatibleClient(providerID: "p", baseURL: base, apiKey: nil, transport: FakeTransport())
    let decl = ToolDeclaration(name: "open", description: "Open a thing", parameters: .object(["target": .string()], required: ["target"]))
    let req = try c.makeRequest(ModelRequest(model: "m", system: "", messages: [.user("x")], tools: [decl]))
    let body = try JSONValue(parsing: String(decoding: req.httpBody!, as: UTF8.self))
    #expect(req.value(forHTTPHeaderField: "Authorization") == nil)
    #expect(body["tools"]?[0]?["function"]?["name"] == .string("open"))
    #expect(body["tools"]?[0]?["function"]?["parameters"]?["required"] == .array([.string("target")]))
    #expect(body["tool_choice"] == .string("auto"))
}

@Test func streamAssemblesSplitToolCallArguments() async throws {
    let t = FakeTransport(lines: [
        #"data: {"choices":[{"delta":{"content":"<thi"}}]}"#,
        #"data: {"choices":[{"delta":{"content":"nk>plan</think>On it."}}]}"#,
        #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","function":{"name":"open","arguments":"{\"tar"}}]}}]}"#,
        #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"get\":\"Safari\"}"}}]}}]}"#,
        #"data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":10,"completion_tokens":5}}"#,
        "data: [DONE]"])
    let events = try await collect(OpenAICompatibleClient(providerID: "nvidia", baseURL: base, apiKey: nil, transport: t),
                                   ModelRequest(model: "m", system: "", messages: [.user("open safari")], tools: []))
    let text = events.compactMap { if case .text(let s) = $0 { return s }; return nil }.joined()
    #expect(text == "On it.")
    #expect(events.contains(.toolCall(ToolCall(id: "c1", name: "open", arguments: .object(["target": .string("Safari")])))))
    #expect(events.contains(.usage(input: 10, output: 5)))
}

@Test func invalidArgumentsAreFlagged() async throws {
    let t = FakeTransport(lines: [
        #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","function":{"name":"open","arguments":"{bad"}}]},"finish_reason":"tool_calls"}]}"#])
    let events = try await collect(OpenAICompatibleClient(providerID: "p", baseURL: base, apiKey: nil, transport: t),
                                   ModelRequest(model: "m", system: "", messages: [], tools: []))
    let call = events.compactMap { if case .toolCall(let c) = $0 { return c }; return nil }.first
    #expect(call?.arguments == .string("{bad"))
    #expect(call?.meta["invalidArguments"] == .bool(true))
}

// MARK: thinking effort (2026-12-15: two thirds of the slow brain time was the model writing hidden thinking)

/// Refuses any request that carries `reasoning_effort`, and answers the rest.
private final class NoReasoningTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var bodies: [String] = []
    var sent: [String] { lock.withLock { bodies } }
    func lines(_ request: URLRequest) async throws -> AsyncThrowingStream<String, Error> {
        let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        lock.withLock { bodies.append(body) }
        if body.contains("reasoning_effort") { throw ProviderError.badRequest("unknown field reasoning_effort") }
        let lines = [#"data: {"choices":[{"delta":{"content":"hi"},"finish_reason":"stop"}]}"#, "data: [DONE]"]
        return AsyncThrowingStream { c in lines.forEach { c.yield($0) }; c.finish() }
    }
}

@Test func theThinkingEffortIsSentWhenAsked() throws {
    let c = OpenAICompatibleClient(providerID: "nvidia", baseURL: base, apiKey: "k", transport: FakeTransport())
    let req = try c.makeRequest(ModelRequest(model: "effort-sent", system: "", messages: [.user("x")], tools: [], reasoning: "low"))
    let body = try JSONValue(parsing: String(decoding: req.httpBody!, as: UTF8.self))
    #expect(body["reasoning_effort"] == .string("low"))
    let plain = try c.makeRequest(ModelRequest(model: "effort-sent", system: "", messages: [.user("x")], tools: []))
    #expect(try JSONValue(parsing: String(decoding: plain.httpBody!, as: UTF8.self))["reasoning_effort"] == nil)
}

@Test func aProviderThatRefusesTheThinkingSettingStillAnswers() async throws {
    let t = NoReasoningTransport()
    let c = OpenAICompatibleClient(providerID: "strict", baseURL: base, apiKey: "k", transport: t)
    let r = ModelRequest(model: "refuses-effort", system: "", messages: [.user("x")], tools: [], reasoning: "low")
    let first = try await collect(c, r)
    #expect(first.contains(.text("hi")))
    #expect(t.sent.count == 2)
    // Remembered: the next request leaves it out from the start.
    let second = try await collect(c, r)
    #expect(second.contains(.text("hi")))
    #expect(t.sent.count == 3)
    #expect(!t.sent[2].contains("reasoning_effort"))
}

/// Refuses only `reasoning_effort: none`.
private final class NoNoneTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var bodies: [String] = []
    var sent: [String] { lock.withLock { bodies } }
    func lines(_ request: URLRequest) async throws -> AsyncThrowingStream<String, Error> {
        let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        lock.withLock { bodies.append(body) }
        if body.contains(#""reasoning_effort":"none""#) { throw ProviderError.badRequest("unknown value none") }
        let lines = [#"data: {"choices":[{"delta":{"content":"hi"},"finish_reason":"stop"}]}"#, "data: [DONE]"]
        return AsyncThrowingStream { c in lines.forEach { c.yield($0) }; c.finish() }
    }
}

@Test func aProviderThatRefusesNoThinkingGetsLowInstead() async throws {
    let t = NoNoneTransport()
    let c = OpenAICompatibleClient(providerID: "strict", baseURL: base, apiKey: "k", transport: t)
    let r = ModelRequest(model: "refuses-none", system: "", messages: [.user("x")], tools: [], reasoning: "none")
    #expect(try await collect(c, r).contains(.text("hi")))
    #expect(t.sent.count == 2 && t.sent[1].contains(#""reasoning_effort":"low""#))
    _ = try await collect(c, r)
    #expect(t.sent.count == 3 && t.sent[2].contains(#""reasoning_effort":"low""#))
    // A request that wants "low" for this model is not affected by "none" being refused.
    let low = try c.makeRequest(ModelRequest(model: "refuses-none", system: "", messages: [.user("x")], tools: [], reasoning: "low"))
    #expect(String(decoding: low.httpBody!, as: UTF8.self).contains(#""reasoning_effort":"low""#))
}
