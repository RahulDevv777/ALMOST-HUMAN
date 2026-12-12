import CryptoKit
import Foundation

/// What a browser sign-in gave us. Lives only in the Keychain.
public struct OAuthTokens: Codable, Sendable, Equatable {
    public var access: String
    public var refresh: String?
    public var expires: Date?
    public let clientID: String
    public let tokenURL: URL
    public let resource: String
    /// Only for an app the owner made themselves on the service's site.
    public var secret: String? = nil
}

/// An app the owner made on the service's own site, for a service that won't register Almost Human by itself.
public struct OAuthApp: Sendable, Equatable {
    public static let port = 53682
    public static var returnAddress: String { "http://127.0.0.1:\(port)/callback" }
    public let id: String
    public let secret: String?
    public init(id: String, secret: String?) { self.id = id; self.secret = secret }
}

/// Where sign-in tokens are kept (the Keychain, in the app).
public struct OAuthStore: Sendable {
    public let load: @Sendable (String) -> OAuthTokens?
    public let save: @Sendable (String, OAuthTokens) throws -> Void
    public init(load: @escaping @Sendable (String) -> OAuthTokens?, save: @escaping @Sendable (String, OAuthTokens) throws -> Void) {
        self.load = load; self.save = save
    }
}

/// The small local web address the service sends the browser back to.
public protocol LoginReceiver: Sendable {
    /// Starts listening on this Mac only; returns the port.
    func start(port: Int?) async throws -> Int
    /// The one return visit that carries this `state`; others are answered and ignored.
    func wait(state: String, timeout: Duration) async throws -> URL
    func stop()
}

/// Browser sign-in as the MCP standard describes it: find the service's sign-in page from its own answer, register
/// Almost Human with it, send the owner to the browser, and trade the code that comes back for a token.
public enum OAuth {
    struct Discovery: Equatable {
        let authURL: URL, tokenURL: URL, registerURL: URL?, resource: String, scope: String?
    }

    // MARK: Whole sign-in

    public static func signIn(server: URL, app: OAuthApp? = nil, transport: MCPTransport, receiver: LoginReceiver, open: @Sendable (URL) -> Bool,
                              now: @Sendable () -> Date = { Date() }) async throws -> OAuthTokens {
        let d = try await discover(server, transport)
        let port = try await receiver.start(port: app == nil ? nil : OAuthApp.port)
        defer { receiver.stop() }
        let redirect = "http://127.0.0.1:\(port)/callback"
        let clientID: String
        if let app { clientID = app.id } else {
            guard let reg = d.registerURL else { throw MCPError.said("it needs you to make your own app on its site first.") }
            clientID = try await register(reg, redirect: redirect, transport)
        }
        let verifier = random(32), state = random(24)
        let challenge = base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
        var q: [(String, String)] = [("response_type", "code"), ("client_id", clientID), ("redirect_uri", redirect), ("state", state),
                                     ("code_challenge", challenge), ("code_challenge_method", "S256"), ("resource", d.resource)]
        if let scope = d.scope { q.append(("scope", scope)) }
        var c = URLComponents(url: d.authURL, resolvingAgainstBaseURL: false)!
        c.queryItems = (c.queryItems ?? []) + q.map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let page = c.url, open(page) else { throw MCPError.said("I couldn't open your browser.") }
        let back = try await receiver.wait(state: state, timeout: .seconds(300))
        let items = URLComponents(url: back, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let e = items.first(where: { $0.name == "error" })?.value { throw MCPError.said("sign-in was not completed (\(e.prefix(60)))") }
        guard let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty else { throw MCPError.badAnswer }
        return try await token(d.tokenURL, ["grant_type": "authorization_code", "code": code, "redirect_uri": redirect, "client_id": clientID,
                                            "code_verifier": verifier, "resource": d.resource], clientID: clientID, resource: d.resource,
                               keepRefresh: nil, secret: app?.secret, transport, now())
    }

    public static func refresh(_ t: OAuthTokens, transport: MCPTransport, now: Date = Date()) async throws -> OAuthTokens {
        guard let r = t.refresh else { throw MCPError.signInAgain }
        return try await token(t.tokenURL, ["grant_type": "refresh_token", "refresh_token": r, "client_id": t.clientID, "resource": t.resource],
                               clientID: t.clientID, resource: t.resource, keepRefresh: r, secret: t.secret, transport, now)
    }

    // MARK: Steps

    static func discover(_ server: URL, _ transport: MCPTransport) async throws -> Discovery {
        guard server.scheme == "https", let host = server.host else { throw MCPError.said("sign-in needs an https address.") }
        var probe = URLRequest(url: server)
        probe.httpMethod = "POST"; probe.timeoutInterval = 20
        probe.httpBody = Data(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"Almost Human","version":"1"}}}"#.utf8)
        probe.setValue("application/json", forHTTPHeaderField: "Content-Type")
        probe.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        let first = try await fetch(probe, transport)
        var metaURL = URL(string: "https://\(host)/.well-known/oauth-protected-resource\(server.path)")
        if let h = first.headers["www-authenticate"], let r = h.range(of: #"resource_metadata="([^"]+)""#, options: .regularExpression) {
            let v = h[r].dropFirst(#"resource_metadata=""#.count).dropLast()
            metaURL = URL(string: String(v))
        }
        guard let metaURL, metaURL.scheme == "https", metaURL.host == host else { throw MCPError.said("its sign-in details point somewhere I won't go.") }
        // Some services publish no details of their own: then their own address is the sign-in server.
        let meta = try? await json(metaURL, transport)
        if meta == nil, first.status != 401 { throw MCPError.said("it doesn't ask for a sign-in.") }
        let said = meta?["resource"]?.stringValue ?? server.absoluteString
        if let meta { _ = meta; guard covers(said, server) else { throw MCPError.said("its sign-in details are for a different address.") } }
        let issuer = meta?["authorization_servers"]?.arrayValue?.first?.stringValue ?? "https://\(host)"
        guard let issuerURL = URL(string: issuer), issuerURL.scheme == "https", let ihost = issuerURL.host else { throw MCPError.said("it has no sign-in page I can use.") }
        let path = issuerURL.path == "/" ? "" : issuerURL.path
        var found: JSONValue?
        for p in ["oauth-authorization-server", "openid-configuration"] {
            var candidates = [URL(string: "https://\(ihost)/.well-known/\(p)\(path)")]
            if !path.isEmpty, p == "openid-configuration" { candidates.append(URL(string: "https://\(ihost)\(path)/.well-known/\(p)")) }
            for u in candidates.compactMap({ $0 }) {
                if let m = try? await json(u, transport), m["token_endpoint"] != nil { found = m; break }
            }
            if found != nil { break }
        }
        guard let a = found else { throw MCPError.said("I couldn't find its sign-in page.") }
        func https(_ k: String) -> URL? { a[k]?.stringValue.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil } }
        guard let auth = https("authorization_endpoint"), let tok = https("token_endpoint") else { throw MCPError.said("its sign-in page isn't safe to use.") }
        guard a["code_challenge_methods_supported"]?.arrayValue?.contains(where: { $0.stringValue == "S256" }) == true else {
            throw MCPError.said("its sign-in isn't safe enough for me to use.")
        }
        let reg = https("registration_endpoint")
        let offered = (meta?["scopes_supported"]?.arrayValue ?? a["scopes_supported"]?.arrayValue ?? []).compactMap(\.stringValue)
        let wanted = ["read", "offline_access"].filter(offered.contains)
        return Discovery(authURL: auth, tokenURL: tok, registerURL: reg, resource: said, scope: wanted.isEmpty ? nil : wanted.joined(separator: " "))
    }

    static func register(_ url: URL, redirect: String, _ transport: MCPTransport) async throws -> String {
        var r = URLRequest(url: url)
        r.httpMethod = "POST"; r.timeoutInterval = 20
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.httpBody = Data(JSONValue.object([
            "client_name": .string("Almost Human"), "redirect_uris": .array([.string(redirect)]),
            "grant_types": .array([.string("authorization_code"), .string("refresh_token")]),
            "response_types": .array([.string("code")]), "token_endpoint_auth_method": .string("none"),
        ] as [String: JSONValue]).encoded().utf8)
        let reply = try await fetch(r, transport)
        guard (200..<300).contains(reply.status), let v = try? JSONValue(parsing: reply.text), let id = v["client_id"]?.stringValue, !id.isEmpty else {
            throw MCPError.said("it wouldn't let me register for sign-in.")
        }
        return id
    }

    private static func token(_ url: URL, _ form: [String: String], clientID: String, resource: String, keepRefresh: String?, secret: String?,
                              _ transport: MCPTransport, _ now: Date) async throws -> OAuthTokens {
        var form = form
        if let secret, !secret.isEmpty { form["client_secret"] = secret }
        var r = URLRequest(url: url)
        r.httpMethod = "POST"; r.timeoutInterval = 20
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.httpBody = Data(form.sorted { $0.key < $1.key }.map { "\($0.key)=\(escape($0.value))" }.joined(separator: "&").utf8)
        let reply = try await fetch(r, transport)
        // A refused refresh means the sign-in is over; a service that is down is not that.
        guard (200..<300).contains(reply.status) else {
            throw (400..<500).contains(reply.status) && reply.status != 429 ? MCPError.signInAgain : MCPError.status(reply.status)
        }
        guard let v = try? JSONValue(parsing: reply.text), let access = v["access_token"]?.stringValue, !access.isEmpty else { throw MCPError.badAnswer }
        let life: Double? = { if case .number(let n)? = v["expires_in"] { return n } else { return nil } }()
        return OAuthTokens(access: access, refresh: v["refresh_token"]?.stringValue ?? keepRefresh,
                           expires: life.map { now.addingTimeInterval($0) }, clientID: clientID, tokenURL: url, resource: resource, secret: secret)
    }

    // MARK: Helpers

    private struct Got { let status: Int; let headers: [String: String]; let text: String }

    private static func fetch(_ request: URLRequest, _ transport: MCPTransport) async throws -> Got {
        let reply = try await transport.post(request)
        var lines: [String] = []
        for try await l in reply.lines { lines.append(l) }
        return Got(status: reply.status, headers: reply.headers, text: lines.joined(separator: "\n"))
    }

    private static func json(_ url: URL, _ transport: MCPTransport) async throws -> JSONValue {
        var r = URLRequest(url: url)
        r.httpMethod = "GET"; r.timeoutInterval = 20
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        let got = try await fetch(r, transport)
        guard got.status == 200, let v = try? JSONValue(parsing: got.text) else { throw MCPError.badAnswer }
        return v
    }

    private static func trimmed(_ s: String) -> String { s.hasSuffix("/") ? String(s.dropLast()) : s }

    /// The service's stated address is this one, or the same site's wider address that this one sits under.
    private static func covers(_ stated: String, _ server: URL) -> Bool {
        guard let r = URL(string: stated), r.scheme == server.scheme, r.host == server.host, r.port == server.port else { return false }
        let a = trimmed(r.path), b = trimmed(server.path)
        return a.isEmpty || a == b || b.hasPrefix(a + "/")
    }

    private static func escape(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")) ?? ""
    }

    private static func random(_ n: Int) -> String {
        var g = SystemRandomNumberGenerator()
        return base64url(Data((0..<n).map { _ in UInt8.random(in: 0...255, using: &g) }))
    }

    private static func base64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

/// Hands out a service's sign-in token, renewing it when it is about to end. Only one renewal runs at a time, because
/// many services retire the old renewal key the moment it is used.
public actor OAuthTokenSource {
    private let id: String, store: OAuthStore, transport: MCPTransport, now: @Sendable () -> Date
    private var renewing: Task<OAuthTokens, Error>?

    public init(id: String, store: OAuthStore, transport: MCPTransport, now: @escaping @Sendable () -> Date = { Date() }) {
        self.id = id; self.store = store; self.transport = transport; self.now = now
    }

    /// `rejected` is a token the service just turned down: a new one is made only if nobody has already.
    public func token(rejected: String?) async throws -> String? {
        guard let t = store.load(id) else { return nil }
        if let rejected {
            if t.access != rejected { return t.access }
        } else if t.expires.map({ $0.timeIntervalSince(now()) > 60 }) ?? true {
            return t.access
        }
        if let renewing { return try await renewing.value.access }
        let task = Task { try await OAuth.refresh(t, transport: transport, now: now()) }
        renewing = task
        defer { renewing = nil }
        let fresh = try await task.value
        try? store.save(id, fresh)
        return fresh.access
    }
}
