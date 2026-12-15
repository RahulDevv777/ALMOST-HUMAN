import Foundation

/// Any provider speaking the OpenAI chat-completions dialect: NVIDIA's hosted endpoints, Ollama, LM Studio,
/// OpenRouter.
public struct OpenAICompatibleClient: ModelClient {
    public let providerID: String
    private let baseURL: URL
    private let apiKey: String?
    private let transport: HTTPTransport

    public init(providerID: String, baseURL: URL, apiKey: String?, transport: HTTPTransport) {
        self.providerID = providerID; self.baseURL = baseURL; self.apiKey = apiKey; self.transport = transport
    }

    public func makeRequest(_ r: ModelRequest) throws -> URLRequest {
        var req = URLRequest(url: baseURL.appendingPathComponent("chat/completions"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey, !apiKey.isEmpty { req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }

        var messages: [JSONValue] = []
        if !r.system.isEmpty { messages.append(.object(["role": .string("system"), "content": .string(r.system)])) }
        // Images from tool results go in one user message after the whole run of tool messages:
        // a user message between two tool messages is rejected.
        var pendingImages: [JSONValue] = []
        func flushImages() {
            guard !pendingImages.isEmpty else { return }
            messages.append(.object(["role": .string("user"), "content": .array(pendingImages)]))
            pendingImages = []
        }
        for m in r.messages {
            if m.role != .tool { flushImages() }
            messages += Self.encode(m)
            if m.role == .tool, !m.images.isEmpty {
                pendingImages.append(.object(["type": .string("text"), "text": .string("Image from \(m.toolName ?? "a tool").")]))
                pendingImages += m.images.map(Self.dataURL)
            }
        }
        flushImages()

        var body: [String: JSONValue] = [
            "model": .string(r.model), "stream": .bool(true),
            "stream_options": .object(["include_usage": .bool(true)]), "messages": .array(messages),
        ]
        if let max = r.maxOutputTokens { body["max_tokens"] = .number(Double(max)) }
        if let effort = ReasoningSupport.effort(providerID, r.model, wanted: r.reasoning) { body["reasoning_effort"] = .string(effort) }
        if !r.tools.isEmpty {
            body["tools"] = .array(r.tools.map { t in
                .object(["type": .string("function"), "function": .object([
                    "name": .string(t.name), "description": .string(t.description), "parameters": t.parameters.jsonValue(),
                ])])
            })
            body["tool_choice"] = .string("auto")
        }
        req.httpBody = Data(JSONValue.object(body).encoded().utf8)
        return req
    }

    private static func dataURL(_ i: ImageData) -> JSONValue {
        .object(["type": .string("image_url"), "image_url": .object(["url": .string("data:\(i.mimeType);base64,\(i.data.base64EncodedString())")])])
    }

    private static func encode(_ m: ChatMessage) -> [JSONValue] {
        switch m.role {
        case .user:
            if m.images.isEmpty { return [.object(["role": .string("user"), "content": .string(m.text)])] }
            let parts: [JSONValue] = [.object(["type": .string("text"), "text": .string(m.text)])] + m.images.map(dataURL)
            return [.object(["role": .string("user"), "content": .array(parts)])]
        case .assistant:
            var o: [String: JSONValue] = ["role": .string("assistant"), "content": m.text.isEmpty ? .null : .string(m.text)]
            if !m.toolCalls.isEmpty {
                o["tool_calls"] = .array(m.toolCalls.map { c in
                    // Unreadable arguments are not sent back: servers parse history arguments and would reject them.
                    let args = c.meta["invalidArguments"] == .bool(true) ? "{}" : (c.arguments.stringValue ?? c.arguments.encoded())
                    return .object(["id": .string(c.id), "type": .string("function"),
                                    "function": .object(["name": .string(c.name), "arguments": .string(args)])])
                })
            }
            return [.object(o)]
        case .tool:
            return [.object(["role": .string("tool"), "tool_call_id": .string(m.toolCallID ?? ""), "content": .string(m.text)])]
        }
    }

    public func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { cont in
            let task = Task {
                do {
                    // A provider that doesn't know a thinking setting is asked again with the next one ("none", then
                    // "low", then nothing), and never sent the refused one again: a refused setting must not cost the
                    // owner an answer.
                    func open() async throws -> AsyncThrowingStream<String, Error> {
                        for _ in 0..<2 {
                            do { return try await transport.lines(try makeRequest(request)) } catch let e as ProviderError {
                                guard case .badRequest = e, let sent = ReasoningSupport.effort(providerID, request.model, wanted: request.reasoning) else { throw e }
                                ReasoningSupport.markRefused(providerID, request.model, sent)
                                NSLog("[almost-human] %@ refused reasoning_effort %@; asking again", request.model, sent)
                            }
                        }
                        return try await transport.lines(try makeRequest(request))
                    }
                    let lines = try await open()
                    var think = ThinkFilter()
                    var calls: [Int: (id: String, name: String, args: String)] = [:]
                    var flushed = false
                    func flushCalls() {
                        guard !flushed else { return }
                        flushed = true
                        for index in calls.keys.sorted() {
                            let c = calls[index]!
                            cont.yield(.toolCall(Self.toolCall(id: c.id.isEmpty ? "call-\(index)" : c.id, name: c.name, raw: c.args)))
                        }
                    }
                    for try await line in lines {
                        guard let payload = SSE.data(line) else { continue }
                        guard let json = try? JSONValue(parsing: payload) else { throw ProviderError.malformed(String(payload.prefix(200))) }
                        if let err = json["error"] {
                            throw ProviderError.classify(status: err["code"]?.intValue ?? 500, headers: [:], body: err.encoded())
                        }
                        if let u = json["usage"], u != .null {
                            cont.yield(.usage(input: u["prompt_tokens"]?.intValue ?? 0, output: u["completion_tokens"]?.intValue ?? 0))
                        }
                        guard let choice = json["choices"]?[0] else { continue }
                        cont.yield(.working)
                        let delta = choice["delta"]
                        if let text = delta?["content"]?.stringValue {
                            let shown = think.push(text)
                            if !shown.isEmpty { cont.yield(.text(shown)) }
                        }
                        for tc in delta?["tool_calls"]?.arrayValue ?? [] {
                            let i = tc["index"]?.intValue ?? 0
                            var c = calls[i] ?? (id: "", name: "", args: "")
                            if let id = tc["id"]?.stringValue, c.id.isEmpty { c.id = id }
                            if let n = tc["function"]?["name"]?.stringValue, c.name.isEmpty { c.name = n }
                            c.args += tc["function"]?["arguments"]?.stringValue ?? ""
                            calls[i] = c
                        }
                        if let reason = choice["finish_reason"]?.stringValue {
                            let rest = think.flush()
                            if !rest.isEmpty { cont.yield(.text(rest)) }
                            flushCalls()
                            cont.yield(.finished(reason))
                        }
                    }
                    let rest = think.flush()
                    if !rest.isEmpty { cont.yield(.text(rest)) }
                    flushCalls()
                    cont.finish()
                } catch {
                    cont.finish(throwing: error)
                }
            }
            cont.onTermination = { _ in task.cancel() }
        }
    }

    private static func toolCall(id: String, name: String, raw: String) -> ToolCall {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return ToolCall(id: id, name: name, arguments: .object([:])) }
        if let v = try? JSONValue(parsing: trimmed), v.objectValue != nil { return ToolCall(id: id, name: name, arguments: v) }
        return ToolCall(id: id, name: name, arguments: .string(raw), meta: ["invalidArguments": .bool(true)])
    }
}

/// Thinking settings a provider rejected for a model, so they are not sent for it again.
enum ReasoningSupport {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var refusedModels: Set<String> = []
    static func refused(_ provider: String, _ model: String, _ effort: String) -> Bool {
        lock.withLock { refusedModels.contains(provider + ":" + model + ":" + effort) }
    }
    static func markRefused(_ provider: String, _ model: String, _ effort: String) {
        _ = lock.withLock { refusedModels.insert(provider + ":" + model + ":" + effort) }
    }
    /// The setting to send: the one asked for; "low" when a lighter one was refused; nothing when "low" was too.
    static func effort(_ provider: String, _ model: String, wanted: String?) -> String? {
        guard let wanted else { return nil }
        if !refused(provider, model, wanted) { return wanted }
        if wanted != "low", !refused(provider, model, "low") { return "low" }
        return nil
    }
    static func reset() { lock.withLock { refusedModels = [] } }
}

/// Removes `<think>…</think>` reasoning that some open models write into their reply text, even when the
/// tags are split across stream chunks.
struct ThinkFilter {
    private var buffer = ""
    private var inside = false
    private var trimNext = false
    private static let open = "<think>", close = "</think>"

    mutating func push(_ text: String) -> String {
        buffer += text
        var out = ""
        while true {
            if inside {
                if let r = buffer.range(of: Self.close) {
                    buffer = String(buffer[r.upperBound...]); inside = false; trimNext = true
                } else {
                    buffer = String(buffer.suffix(Self.close.count - 1)); return out
                }
            } else {
                if let r = buffer.range(of: Self.open) {
                    out += emit(String(buffer[..<r.lowerBound])); buffer = String(buffer[r.upperBound...]); inside = true
                } else {
                    let keep = Self.partialSuffix(buffer)
                    out += emit(String(buffer.dropLast(keep))); buffer = String(buffer.suffix(keep)); return out
                }
            }
        }
    }

    mutating func flush() -> String {
        defer { buffer = "" }
        return inside ? "" : emit(buffer)
    }

    private mutating func emit(_ s: String) -> String {
        guard trimNext else { return s }
        let t = String(s.drop { $0.isWhitespace })
        if !t.isEmpty { trimNext = false }
        return t
    }

    /// How many trailing characters could be the start of `<think>`.
    private static func partialSuffix(_ s: String) -> Int {
        for n in stride(from: min(open.count - 1, s.count), to: 0, by: -1) where open.hasPrefix(String(s.suffix(n))) { return n }
        return 0
    }
}
