import Foundation

public enum MCPError: Error, Equatable, Sendable {
    case unreachable, refused, signInAgain, busy, moved, version, expired, badAnswer, tooLarge
    case status(Int)
    /// The service's own error words, cut short.
    case said(String)

    public func message(_ service: String) -> String {
        switch self {
        case .unreachable: return "\(service) couldn't be reached. Check the internet and try again."
        case .refused: return "\(service) refused the key. Disconnect it in Settings, Connections, and connect it again."
        case .signInAgain: return "\(service) needs you to sign in again. Go to Settings, Connections, Disconnect it and sign in once more."
        case .busy: return "\(service) says its limit is used up for now. Try again later."
        case .moved: return "\(service) has moved its address, so I didn't follow it."
        case .version: return "\(service) speaks a connection version I don't know yet."
        case .expired: return "\(service) ended the connection. Ask me again."
        case .badAnswer: return "\(service) sent an answer I couldn't read."
        case .tooLarge: return "\(service) sent more than I'll read."
        case .status(let n): return "\(service) answered with error \(n)."
        case .said(let words): return "\(service) said: \(words)"
        }
    }
}

public struct MCPReply: Sendable {
    public let status: Int
    /// Names in lower case.
    public let headers: [String: String]
    public let lines: AsyncThrowingStream<String, Error>
    public init(status: Int, headers: [String: String], lines: AsyncThrowingStream<String, Error>) {
        self.status = status; self.headers = headers; self.lines = lines
    }
}

public protocol MCPTransport: Sendable {
    func post(_ request: URLRequest) async throws -> MCPReply
}

/// HTTPS only to the address asked for: redirects are not followed (they could carry the key elsewhere), nothing is
/// cached or kept as cookies, and no answer is read past `limit` bytes.
public final class URLSessionMCPTransport: MCPTransport {
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }
    private let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    private let limit = 1_000_000

    public init() {}

    public func post(_ request: URLRequest) async throws -> MCPReply {
        let bytes: URLSession.AsyncBytes, response: URLResponse
        do { (bytes, response) = try await session.bytes(for: request) } catch { throw MCPError.unreachable }
        guard let http = response as? HTTPURLResponse else { throw MCPError.badAnswer }
        var headers: [String: String] = [:]
        for (k, v) in http.allHeaderFields { headers["\(k)".lowercased()] = "\(v)" }
        let limit = self.limit
        let lines = AsyncThrowingStream<String, Error> { cont in
            let task = Task {
                var line: [UInt8] = [], total = 0
                func send() {
                    if line.last == 13 { line.removeLast() }
                    cont.yield(String(decoding: line, as: UTF8.self))
                    line.removeAll(keepingCapacity: true)
                }
                do {
                    for try await b in bytes {
                        total += 1
                        if total > limit { throw MCPError.tooLarge }
                        if b == 10 { send() } else { line.append(b) }
                    }
                    if !line.isEmpty { send() }
                    cont.finish()
                } catch let e as MCPError {
                    cont.finish(throwing: e)
                } catch {
                    cont.finish(throwing: MCPError.unreachable)
                }
            }
            cont.onTermination = { _ in task.cancel(); bytes.task.cancel() }
        }
        return MCPReply(status: http.statusCode, headers: headers, lines: lines)
    }
}

public struct MCPTool: Sendable, Equatable {
    public let name: String
    public let description: String
    public let schema: JSONValue
    public let readOnly: Bool
}

/// A small client for MCP "Streamable HTTP": initialize, list the actions, call one. One session, started once
/// however many calls arrive together.
public actor MCPClient {
    static let offered = "2025-11-25"
    private static let understood: Set<String> = ["2025-11-25", "2025-06-18", "2025-03-26"]
    private static let deadline = Duration.seconds(25)

    private struct Session: Sendable, Equatable { let number: Int; var id: String?; var version: String }

    private let url: URL
    /// Gives the key or sign-in token to use. `rejected` is one the service just turned down, if any.
    public typealias KeyProvider = @Sendable (_ rejected: String?) async throws -> String?
    private let keys: KeyProvider
    private let transport: MCPTransport
    private var session: Session?
    private var starting: Task<Session, Error>?
    private var lastID = 0, started = 0

    public init(url: URL, key: String?, transport: MCPTransport) {
        self.url = url; self.keys = { _ in key }; self.transport = transport
    }

    public init(url: URL, keys: @escaping KeyProvider, transport: MCPTransport) {
        self.url = url; self.keys = keys; self.transport = transport
    }

    public func ready() async throws { _ = try await current() }

    public func tools() async throws -> [MCPTool] {
        var found: [MCPTool] = [], cursor: String?
        for _ in 0..<5 {
            let result = try await ask("tools/list", cursor.map { .object(["cursor": .string($0)]) } ?? .object([:]))
            guard let list = result["tools"]?.arrayValue else { throw MCPError.badAnswer }
            found += list.compactMap { t in
                guard let name = t["name"]?.stringValue, !name.isEmpty else { return nil }
                return MCPTool(name: name, description: t["description"]?.stringValue ?? "",
                               schema: t["inputSchema"] ?? .object([:]), readOnly: t["annotations"]?["readOnlyHint"]?.boolValue == true)
            }
            cursor = result["nextCursor"]?.stringValue
            if cursor == nil { break }
        }
        return found
    }

    public func call(_ name: String, _ arguments: JSONValue) async throws -> (text: String, failed: Bool) {
        let result = try await ask("tools/call", .object(["name": .string(name), "arguments": arguments]))
        let parts = result["content"]?.arrayValue ?? []
        var text = parts.compactMap { $0["type"]?.stringValue == "text" ? $0["text"]?.stringValue : nil }.joined(separator: "\n")
        if text.isEmpty { text = result["structuredContent"]?.encoded() ?? (parts.isEmpty ? "(nothing came back)" : "(it sent something that isn't text)") }
        return (text, result["isError"]?.boolValue == true)
    }

    private func ask(_ method: String, _ params: JSONValue) async throws -> JSONValue {
        let used = try await current()
        do {
            return try await request(method, params, in: used)
        } catch MCPError.expired {
            // The service forgot the session, so it did not run this: start again, once.
            if session == used { session = nil }
            return try await request(method, params, in: try await current())
        }
    }

    private func current() async throws -> Session {
        if let session { return session }
        if let starting { return try await starting.value }
        let task = Task { try await self.start() }
        starting = task
        defer { starting = nil }
        let s = try await task.value
        session = s
        return s
    }

    private func start() async throws -> Session {
        started += 1
        lastID += 1
        let hello = JSONValue.object(["protocolVersion": .string(Self.offered), "capabilities": .object([:]),
                                      "clientInfo": .object(["name": .string("Almost Human"), "version": .string("1")])])
        let (result, headers) = try await send("initialize", hello, id: lastID, in: nil)
        guard let version = result["protocolVersion"]?.stringValue, Self.understood.contains(version) else { throw MCPError.version }
        let s = Session(number: started, id: headers["mcp-session-id"], version: version)
        _ = try await send("notifications/initialized", nil, id: nil, in: s)
        return s
    }

    private func request(_ method: String, _ params: JSONValue, in s: Session) async throws -> JSONValue {
        lastID += 1
        return try await send(method, params, id: lastID, in: s).result
    }

    private func send(_ method: String, _ params: JSONValue?, id: Int?, in s: Session?) async throws -> (result: JSONValue, headers: [String: String]) {
        let key = try await keys(nil)
        do {
            return try await send(method, params, id: id, in: s, key: key)
        } catch MCPError.refused {
            // A sign-in token may just have run out: get a new one and try again, once.
            guard let fresh = try await keys(key), fresh != key else { throw MCPError.refused }
            return try await send(method, params, id: id, in: s, key: fresh)
        }
    }

    private func send(_ method: String, _ params: JSONValue?, id: Int?, in s: Session?, key: String?) async throws
        -> (result: JSONValue, headers: [String: String]) {
        var body: [String: JSONValue] = ["jsonrpc": .string("2.0"), "method": .string(method)]
        if let params { body["params"] = params }
        if let id { body["id"] = .number(Double(id)) }
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.timeoutInterval = 20
        r.httpBody = Data(JSONValue.object(body).encoded().utf8)
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if let key, !key.isEmpty { r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        if let s {
            r.setValue(s.version, forHTTPHeaderField: "MCP-Protocol-Version")
            if let sid = s.id { r.setValue(sid, forHTTPHeaderField: "Mcp-Session-Id") }
        }
        let request = r, transport = self.transport, hasSession = s?.id != nil
        return try await withThrowingTaskGroup(of: (result: JSONValue, headers: [String: String]).self) { g in
            g.addTask { try await Self.exchange(request, id: id, hasSession: hasSession, transport: transport) }
            g.addTask { try await Task.sleep(for: Self.deadline); throw MCPError.unreachable }
            defer { g.cancelAll() }
            return try await g.next()!
        }
    }

    private static func exchange(_ request: URLRequest, id: Int?, hasSession: Bool, transport: MCPTransport) async throws
        -> (result: JSONValue, headers: [String: String]) {
        let reply = try await transport.post(request)
        switch reply.status {
        case 200..<300: break
        case 300..<400: throw MCPError.moved
        case 401, 403: throw MCPError.refused
        case 404 where hasSession: throw MCPError.expired
        case 429: throw MCPError.busy
        default: throw MCPError.status(reply.status)
        }
        guard let id else { return (.null, reply.headers) }
        let message: JSONValue?
        if reply.headers["content-type"]?.lowercased().contains("text/event-stream") == true {
            message = try await answer(id, in: reply.lines)
        } else {
            var all: [String] = []
            for try await line in reply.lines { all.append(line) }
            message = try? JSONValue(parsing: all.joined(separator: "\n"))
        }
        guard let message else { throw MCPError.badAnswer }
        if let error = message["error"] { throw MCPError.said(String((error["message"]?.stringValue ?? "an error").prefix(200))) }
        guard let result = message["result"] else { throw MCPError.badAnswer }
        return (result, reply.headers)
    }

    /// In an event stream, the message that answers this request: others (progress, the service's own questions) are passed over.
    private static func answer(_ id: Int, in lines: AsyncThrowingStream<String, Error>) async throws -> JSONValue? {
        var data = ""
        for try await line in lines {
            guard line.hasPrefix("data:") else { data = ""; continue }
            data += line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard let m = try? JSONValue(parsing: data) else { continue }
            if m["method"] == nil, m["id"]?.intValue == id { return m }
            data = ""
        }
        return nil
    }
}
