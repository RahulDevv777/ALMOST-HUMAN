import CryptoKit
import Foundation
import Testing
@testable import AlmostHumanCore

// A pretend service with its own sign-in page: no network.
private final class Svc: MCPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [(method: String, url: String, body: String, auth: String?)] = []
    var valid = "a1", resource = "https://svc.test/mcp", registration = true, s256 = true, authURL = "https://auth.test/auth"
    var refreshStatus = 200, serviceAsksForSignIn = true, publishesDetails = true, secretSeen = false

    func log(_ m: String? = nil, _ u: String? = nil) -> [(method: String, url: String, body: String, auth: String?)] {
        lock.withLock { calls }.filter { (m == nil || $0.method == m) && (u == nil || $0.url == u) }
    }

    func post(_ r: URLRequest) async throws -> MCPReply {
        let url = r.url!.absoluteString, method = r.httpMethod ?? "GET", body = String(decoding: r.httpBody ?? Data(), as: UTF8.self)
        let auth = r.value(forHTTPHeaderField: "Authorization")
        lock.withLock { calls.append((method, url, body, auth)) }
        switch (method, url) {
        case ("POST", "https://svc.test/mcp"):
            if auth != "Bearer \(valid)" && serviceAsksForSignIn {
                return reply(401, ["www-authenticate": #"Bearer realm="x", resource_metadata="https://svc.test/.well-known/oauth-protected-resource/mcp""#], "")
            }
            let m = (try? JSONValue(parsing: body)) ?? .null
            guard let id = m["id"] else { return reply(202, [:], "") }
            let result: JSONValue = m["method"]?.stringValue == "initialize"
                ? .object(["protocolVersion": .string("2025-06-18"), "capabilities": .object([:])])
                : .object(["tools": .array([.object(["name": .string("look"), "description": .string("looks"), "inputSchema": .object(["type": .string("object")]),
                                                      "annotations": .object(["readOnlyHint": .bool(true)])])]),
                           "content": .array([.object(["type": .string("text"), "text": .string("found it")])])])
            return reply(200, ["content-type": "application/json"], JSONValue.object(["jsonrpc": .string("2.0"), "id": id, "result": result]).encoded())
        case ("GET", "https://svc.test/.well-known/oauth-protected-resource/mcp"):
            if !publishesDetails { return reply(404, [:], "") }
            return reply(200, [:], #"{"resource":"\#(resource)","authorization_servers":["https://auth.test"],"scopes_supported":["read","write","offline_access"]}"#)
        case ("GET", "https://auth.test/.well-known/oauth-authorization-server"):
            let reg = registration ? #","registration_endpoint":"https://auth.test/reg""# : ""
            let pk = s256 ? #","code_challenge_methods_supported":["S256"]"# : ""
            return reply(200, [:], #"{"authorization_endpoint":"\#(authURL)","token_endpoint":"https://auth.test/token"\#(reg)\#(pk)}"#)
        case ("POST", "https://auth.test/reg"):
            return reply(201, [:], #"{"client_id":"cid"}"#)
        case ("POST", "https://auth.test/token"):
            if body.contains("grant_type=refresh_token") {
                try? await Task.sleep(for: .milliseconds(60))
                if refreshStatus != 200 { return reply(refreshStatus, [:], "{}") }
                return reply(200, [:], #"{"access_token":"a2","refresh_token":"r2","expires_in":3600}"#)
            }
            return reply(200, [:], #"{"access_token":"a1","refresh_token":"r1","expires_in":3600}"#)
        default:
            return reply(404, [:], "")
        }
    }

    private func reply(_ status: Int, _ headers: [String: String], _ text: String) -> MCPReply {
        MCPReply(status: status, headers: headers, lines: AsyncThrowingStream { c in text.split(separator: "\n", omittingEmptySubsequences: false).forEach { c.yield(String($0)) }; c.finish() })
    }
}

private final class Browser: LoginReceiver, @unchecked Sendable {
    private let lock = NSLock()
    private var opened: URL?
    var answer: (String) -> String = { "code=abc&state=\($0)" }
    var page: URL? { lock.withLock { opened } }
    func opener() -> @Sendable (URL) -> Bool { { [self] u in lock.withLock { opened = u }; return true } }
    var asked: Int?
    func start(port: Int?) async throws -> Int { asked = port; return port ?? 4567 }
    func wait(state: String, timeout: Duration) async throws -> URL { URL(string: "http://127.0.0.1:4567/callback?" + answer(state))! }
    func stop() {}
}

private final class Mem: @unchecked Sendable {
    private let lock = NSLock()
    private var t: OAuthTokens?
    var saves = 0
    init(_ t: OAuthTokens?) { self.t = t }
    var tokens: OAuthTokens? { lock.withLock { t } }
    var store: OAuthStore { OAuthStore(load: { [self] _ in lock.withLock { t } }, save: { [self] _, n in lock.withLock { t = n; saves += 1 } }) }
}

private func tokens(access: String = "a1", refresh: String? = "r1", expires: Date? = nil) -> OAuthTokens {
    OAuthTokens(access: access, refresh: refresh, expires: expires, clientID: "cid", tokenURL: URL(string: "https://auth.test/token")!, resource: "https://svc.test/mcp")
}

private let server = URL(string: "https://svc.test/mcp")!

private func form(_ body: String) -> [String: String] {
    Dictionary(uniqueKeysWithValues: body.split(separator: "&").compactMap { p in
        let kv = p.split(separator: "=", maxSplits: 1).map(String.init)
        return kv.count == 2 ? (kv[0], kv[1].removingPercentEncoding ?? kv[1]) : nil
    })
}

@Suite("Browser sign-in") struct OAuthTests {
    @Test func signsInTheStandardWay() async throws {
        let svc = Svc(), browser = Browser()
        let t = try await OAuth.signIn(server: server, transport: svc, receiver: browser, open: browser.opener())
        #expect(t.access == "a1" && t.refresh == "r1" && t.expires != nil && t.clientID == "cid")
        let reg = try JSONValue(parsing: try #require(svc.log("POST", "https://auth.test/reg").first).body)
        #expect(reg["redirect_uris"]?.arrayValue?.first?.stringValue == "http://127.0.0.1:4567/callback")
        #expect(reg["token_endpoint_auth_method"]?.stringValue == "none" && reg["client_name"]?.stringValue == "Almost Human")
        let q = Dictionary(uniqueKeysWithValues: (URLComponents(url: try #require(browser.page), resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(q["code_challenge_method"] == "S256" && q["client_id"] == "cid" && q["resource"] == "https://svc.test/mcp")
        #expect(q["response_type"] == "code" && q["redirect_uri"] == "http://127.0.0.1:4567/callback")
        // Only look-up permissions are asked for, even though the service offers "write".
        #expect(q["scope"] == "read offline_access")
        let exchange = form(try #require(svc.log("POST", "https://auth.test/token").first).body)
        #expect(exchange["grant_type"] == "authorization_code" && exchange["code"] == "abc" && exchange["resource"] == "https://svc.test/mcp")
        let verifier = try #require(exchange["code_verifier"])
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        #expect(challenge == q["code_challenge"])
    }

    @Test func refusesWhatIsNotSafe() async {
        func tries(_ change: (Svc) -> Void) async -> Bool {
            let svc = Svc(); change(svc); let b = Browser()
            return (try? await OAuth.signIn(server: server, transport: svc, receiver: b, open: b.opener())) != nil
        }
        #expect(await tries { _ in } == true)
        #expect(await tries { $0.resource = "https://other.test/mcp" } == false)
        #expect(await tries { $0.registration = false } == false)
        #expect(await tries { $0.s256 = false } == false)
        #expect(await tries { $0.authURL = "http://auth.test/auth" } == false)
        #expect(await tries { $0.valid = "none"; $0.serviceAsksForSignIn = false; $0.publishesDetails = false } == false)
    }

    @Test func aBrowserErrorIsReportedAndNothingIsExchanged() async {
        let svc = Svc(), b = Browser()
        b.answer = { "error=access_denied&state=\($0)" }
        await #expect(throws: MCPError.self) { try await OAuth.signIn(server: server, transport: svc, receiver: b, open: b.opener()) }
        #expect(svc.log("POST", "https://auth.test/token").isEmpty)
    }

    @Test func twoCallsAfterExpiryRenewOnce() async throws {
        let svc = Svc(), mem = Mem(tokens(expires: Date(timeIntervalSinceNow: -5)))
        let src = OAuthTokenSource(id: "x", store: mem.store, transport: svc)
        async let a = src.token(rejected: nil), b = src.token(rejected: nil)
        let got = try await [a, b]
        #expect(got == ["a2", "a2"])
        #expect(svc.log("POST", "https://auth.test/token").count == 1)
        #expect(mem.tokens?.refresh == "r2" && mem.tokens?.access == "a2")
        // Still fresh: no more renewals.
        #expect(try await src.token(rejected: nil) == "a2" && svc.log("POST", "https://auth.test/token").count == 1)
    }

    @Test func aTokenThatIsStillGoodIsNotRenewed() async throws {
        let svc = Svc(), mem = Mem(tokens(expires: Date(timeIntervalSinceNow: 3000)))
        let src = OAuthTokenSource(id: "x", store: mem.store, transport: svc)
        #expect(try await src.token(rejected: nil) == "a1")
        // Refused, but someone already renewed it: hand out the newer one without renewing again.
        #expect(try await src.token(rejected: "old") == "a1")
        #expect(svc.log("POST", "https://auth.test/token").isEmpty)
    }

    @Test func aRefusedRenewalMeansSignInAgain() async {
        let svc = Svc(); svc.refreshStatus = 400
        let src = OAuthTokenSource(id: "x", store: Mem(tokens(expires: Date(timeIntervalSinceNow: -5))).store, transport: svc)
        await #expect(throws: MCPError.signInAgain) { _ = try await src.token(rejected: nil) }
        let down = Svc(); down.refreshStatus = 503
        let src2 = OAuthTokenSource(id: "x", store: Mem(tokens(expires: Date(timeIntervalSinceNow: -5))).store, transport: down)
        await #expect(throws: MCPError.status(503)) { _ = try await src2.token(rejected: nil) }
        let none = OAuthTokenSource(id: "x", store: Mem(tokens(refresh: nil, expires: Date(timeIntervalSinceNow: -5))).store, transport: svc)
        await #expect(throws: MCPError.signInAgain) { _ = try await none.token(rejected: nil) }
    }

    @Test func aClientRetriesOnceWithANewToken() async throws {
        let svc = Svc(); svc.valid = "a2"
        let mem = Mem(tokens(expires: Date(timeIntervalSinceNow: 3000)))
        let src = OAuthTokenSource(id: "x", store: mem.store, transport: svc)
        let client = MCPClient(url: server, keys: { try await src.token(rejected: $0) }, transport: svc)
        #expect(try await client.tools().count == 1)
        #expect(svc.log("POST", "https://auth.test/token").count == 1)
        // A key that stays refused is still refused, not retried forever.
        let same = MCPClient(url: server, keys: { _ in "wrong" }, transport: svc)
        await #expect(throws: MCPError.refused) { _ = try await same.tools() }
    }

    @Test func aConnectedToolKeepsWorkingAfterItsTokenEnds() async throws {
        let svc = Svc()
        let mine = try CustomConnection.make(name: "Svc", address: "https://svc.test/mcp", existing: []).get()
        let mem = Mem(tokens(expires: Date(timeIntervalSinceNow: 3000)))
        let c = Connections(transport: svc, key: { _ in nil }, oauth: mem.store)
        c.set(connected: [mine.id], custom: [mine])
        await c.heard("look in svc")
        let tool = try #require(c.tools().first)
        svc.valid = "a2"   // the service ended the old token
        let out = try await tool.run(.object([:]), ToolContext(turn: 1, callID: "a"))
        #expect(out.text.contains("found it"))
        #expect(mem.tokens?.access == "a2")
    }

    @Test func anAppTheOwnerMadeIsUsedWithoutRegistering() async throws {
        let svc = Svc(); svc.registration = false
        let b = Browser()
        let t = try await OAuth.signIn(server: server, app: OAuthApp(id: "mine", secret: "sec"), transport: svc, receiver: b, open: b.opener())
        #expect(b.asked == OAuthApp.port && t.clientID == "mine" && t.secret == "sec")
        #expect(svc.log("POST", "https://auth.test/reg").isEmpty)
        let exchange = form(try #require(svc.log("POST", "https://auth.test/token").first).body)
        #expect(exchange["client_id"] == "mine" && exchange["client_secret"] == "sec" && exchange["redirect_uri"] == OAuthApp.returnAddress)
        // Without an app of their own, such a service is still refused.
        await #expect(throws: MCPError.self) { _ = try await OAuth.signIn(server: server, transport: svc, receiver: Browser(), open: { _ in true }) }
        // The secret goes along when the token is renewed.
        let mem = Mem(OAuthTokens(access: "a1", refresh: "r1", expires: Date(timeIntervalSinceNow: -5), clientID: "mine",
                                  tokenURL: URL(string: "https://auth.test/token")!, resource: "https://svc.test/mcp", secret: "sec"))
        _ = try await OAuthTokenSource(id: "x", store: mem.store, transport: svc).token(rejected: nil)
        let renewal = svc.log("POST", "https://auth.test/token").last
        #expect(form(try #require(renewal).body)["client_secret"] == "sec")
    }

    @Test func aWiderStatedAddressCoversTheServer() async {
        let wide = Svc(); wide.resource = "https://svc.test"
        let b = Browser()
        #expect((try? await OAuth.signIn(server: server, transport: wide, receiver: b, open: b.opener())) != nil)
        let other = Svc(); other.resource = "https://svc.test/other"
        #expect((try? await OAuth.signIn(server: server, transport: other, receiver: Browser(), open: { _ in true })) == nil)
    }
}
