import Foundation
import Testing
@testable import AlmostHumanCore

@Test func thoughtSignatureRoundTrips() async throws {
    let t = FakeTransport(lines: [#"data: {"candidates":[{"content":{"parts":[{"thought":true,"text":"hmm"},{"functionCall":{"name":"look","args":{"target":"front"}},"thoughtSignature":"SIG"}]},"finishReason":"STOP"}]}"#])
    let c = GeminiClient(apiKey: "k", transport: t)
    var call: ToolCall?
    var texts: [String] = []
    for try await e in c.stream(ModelRequest(model: "g", system: "s", messages: [.user("what's this")], tools: [])) {
        if case .toolCall(let tc) = e { call = tc }
        if case .text(let s) = e { texts.append(s) }
    }
    #expect(texts.isEmpty)
    let got = try #require(call)
    #expect(got.arguments == .object(["target": .string("front")]))
    let next = ModelRequest(model: "g", system: "s", messages: [
        .user("what's this"), .assistant("", calls: [got]), .toolResult(callID: got.id, name: "look", result: .ok("a page")),
    ], tools: [])
    let body = try JSONValue(parsing: String(decoding: c.makeRequest(next).httpBody!, as: UTF8.self))
    let modelPart = body["contents"]?[1]?["parts"]?[0]
    #expect(body["contents"]?[1]?["role"] == .string("model"))
    #expect(modelPart?["thoughtSignature"] == .string("SIG"))
    #expect(modelPart?["functionCall"]?["id"] == nil)
    #expect(body["contents"]?[2]?["parts"]?[0]?["functionResponse"]?["response"]?["output"] == .string("a page"))
    #expect(body["systemInstruction"]?["parts"]?[0]?["text"] == .string("s"))
}

@Test func consecutiveToolResultsMergeAndErrorsUseErrorKey() throws {
    let c = GeminiClient(apiKey: "k", transport: FakeTransport())
    let calls = [ToolCall(id: "a1", name: "x", arguments: .object([:])), ToolCall(id: "a2", name: "y", arguments: .object([:]))]
    let r = ModelRequest(model: "g", system: "", messages: [
        .user("go"), .assistant("", calls: calls),
        .toolResult(callID: "a1", name: "x", result: .ok("one")),
        .toolResult(callID: "a2", name: "y", result: .failed("nope")),
    ], tools: [ToolDeclaration(name: "x", description: "d", parameters: .object([:]))])
    let body = try JSONValue(parsing: String(decoding: c.makeRequest(r).httpBody!, as: UTF8.self))
    let parts = body["contents"]?[2]?["parts"]?.arrayValue ?? []
    #expect(parts.count == 2)
    #expect(parts[0]["functionResponse"]?["id"] == .string("a1"))
    #expect(parts[1]["functionResponse"]?["response"]?["error"] == .string("nope"))
    #expect(body["tools"]?[0]?["functionDeclarations"]?[0]?["name"] == .string("x"))
}

@Test func keyGoesInHeaderNotURL() throws {
    let req = try GeminiClient(apiKey: "SECRET", transport: FakeTransport()).makeRequest(ModelRequest(model: "g", system: "", messages: [.user("x")], tools: []))
    #expect(req.value(forHTTPHeaderField: "x-goog-api-key") == "SECRET")
    #expect(!(req.url!.absoluteString.contains("SECRET")))
    #expect(req.url!.absoluteString.hasSuffix("/models/g:streamGenerateContent?alt=sse"))
}

@Test func streamTextAndUsage() async throws {
    let t = FakeTransport(lines: [
        #"data: {"candidates":[{"content":{"parts":[{"text":"Hello "}]}}]}"#,
        #"data: {"candidates":[{"content":{"parts":[{"text":"there."}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":7,"candidatesTokenCount":3}}"#])
    var events: [ModelEvent] = []
    for try await e in GeminiClient(apiKey: "k", transport: t).stream(ModelRequest(model: "g", system: "", messages: [.user("hi")], tools: [])) { events.append(e) }
    #expect(events == [.text("Hello "), .text("there."), .finished("STOP"), .usage(input: 7, output: 3)])
}
