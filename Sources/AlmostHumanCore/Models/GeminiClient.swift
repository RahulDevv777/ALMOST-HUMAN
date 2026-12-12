import Foundation

/// Google's Gemini API (a free Google AI Studio key works). Streams text and function calls, and keeps
/// Gemini's thought signatures so multi-step tool use keeps working.
public struct GeminiClient: ModelClient {
    public let providerID = "gemini"
    private let apiKey: String
    private let transport: HTTPTransport
    private let baseURL: URL

    public init(apiKey: String, transport: HTTPTransport, baseURL: URL = URL(string: "https://generativelanguage.googleapis.com/v1beta")!) {
        self.apiKey = apiKey; self.transport = transport; self.baseURL = baseURL
    }

    public func makeRequest(_ r: ModelRequest) throws -> URLRequest {
        let url = URL(string: "\(baseURL.absoluteString)/models/\(r.model):streamGenerateContent?alt=sse")!
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")

        var body: [String: JSONValue] = ["contents": .array(Self.contents(r.messages))]
        if !r.system.isEmpty { body["systemInstruction"] = .object(["parts": .array([.object(["text": .string(r.system)])])]) }
        if !r.tools.isEmpty {
            body["tools"] = .array([.object(["functionDeclarations": .array(r.tools.map(Self.declaration))])])
        }
        if let max = r.maxOutputTokens { body["generationConfig"] = .object(["maxOutputTokens": .number(Double(max))]) }
        req.httpBody = Data(JSONValue.object(body).encoded().utf8)
        return req
    }

    private static func declaration(_ t: ToolDeclaration) -> JSONValue {
        var o: [String: JSONValue] = ["name": .string(t.name), "description": .string(t.description)]
        // Gemini rejects an object schema with no properties, so a tool without arguments sends none.
        if case .object(let props, _, _) = t.parameters, props.isEmpty {} else { o["parameters"] = t.parameters.jsonValue() }
        return .object(o)
    }

    private static func inline(_ i: ImageData) -> JSONValue {
        .object(["inlineData": .object(["mimeType": .string(i.mimeType), "data": .string(i.data.base64EncodedString())])])
    }

    private static func contents(_ messages: [ChatMessage]) -> [JSONValue] {
        var out: [JSONValue] = []
        var pendingResponses: [JSONValue] = [], pendingImages: [JSONValue] = []
        func flushTools() {
            guard !pendingResponses.isEmpty else { return }
            out.append(.object(["role": .string("user"), "parts": .array(pendingResponses + pendingImages)]))
            pendingResponses = []; pendingImages = []
        }
        for m in messages {
            if m.role == .tool {
                var fr: [String: JSONValue] = [
                    "name": .string(m.toolName ?? ""),
                    "response": .object([m.isError ? "error" : "output": .string(m.text)]),
                ]
                if let id = m.toolCallID, !id.hasPrefix("local-") { fr["id"] = .string(id) }
                pendingResponses.append(.object(["functionResponse": .object(fr)]))
                pendingImages += m.images.map(inline)
                continue
            }
            flushTools()
            if m.role == .user {
                var parts: [JSONValue] = m.text.isEmpty ? [] : [.object(["text": .string(m.text)])]
                parts += m.images.map(inline)
                out.append(.object(["role": .string("user"), "parts": .array(parts)]))
            } else {
                var parts: [JSONValue] = m.text.isEmpty ? [] : [.object(["text": .string(m.text)])]
                for c in m.toolCalls {
                    var fc: [String: JSONValue] = ["name": .string(c.name), "args": c.arguments.objectValue != nil ? c.arguments : .object([:])]
                    if !c.id.hasPrefix("local-") { fc["id"] = .string(c.id) }
                    var part: [String: JSONValue] = ["functionCall": .object(fc)]
                    if let sig = c.meta["thoughtSignature"] { part["thoughtSignature"] = sig }
                    parts.append(.object(part))
                }
                if !parts.isEmpty { out.append(.object(["role": .string("model"), "parts": .array(parts)])) }
            }
        }
        flushTools()
        return out
    }

    public func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { cont in
            let task = Task {
                do {
                    let lines = try await transport.lines(try makeRequest(request))
                    var usage: (Int, Int)?
                    var n = 0
                    var answered = false
                    for try await line in lines {
                        guard let payload = SSE.data(line) else { continue }
                        guard let json = try? JSONValue(parsing: payload) else { throw ProviderError.malformed(String(payload.prefix(200))) }
                        if let err = json["error"] {
                            throw ProviderError.classify(status: err["code"]?.intValue ?? 500, headers: [:], body: err.encoded())
                        }
                        if let u = json["usageMetadata"] {
                            usage = (u["promptTokenCount"]?.intValue ?? 0, u["candidatesTokenCount"]?.intValue ?? 0)
                        }
                        let candidate = json["candidates"]?[0]
                        for part in candidate?["content"]?["parts"]?.arrayValue ?? [] {
                            if part["thought"]?.boolValue == true { continue }
                            if let fc = part["functionCall"] {
                                n += 1; answered = true
                                var meta: [String: JSONValue] = [:]
                                if let sig = part["thoughtSignature"] { meta["thoughtSignature"] = sig }
                                let args = fc["args"].flatMap { $0.objectValue != nil ? $0 : nil } ?? .object([:])
                                cont.yield(.toolCall(ToolCall(id: fc["id"]?.stringValue ?? "local-\(n)", name: fc["name"]?.stringValue ?? "", arguments: args, meta: meta)))
                            } else if let text = part["text"]?.stringValue, !text.isEmpty {
                                answered = true
                                cont.yield(.text(text))
                            }
                        }
                        if let reason = candidate?["finishReason"]?.stringValue {
                            if reason != "STOP", !answered { throw ProviderError.badRequest("Gemini declined to answer (\(reason)).") }
                            cont.yield(.finished(reason))
                        }
                    }
                    if let (i, o) = usage { cont.yield(.usage(input: i, output: o)) }
                    cont.finish()
                } catch {
                    cont.finish(throwing: error)
                }
            }
            cont.onTermination = { _ in task.cancel() }
        }
    }
}
