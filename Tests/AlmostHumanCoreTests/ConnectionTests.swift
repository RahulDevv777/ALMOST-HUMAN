import Foundation
import Testing
@testable import AlmostHumanCore

// A pretend service: no network, no real key.
private final class Pretend: MCPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [(method: String, body: JSONValue, headers: [String: String])] = []
    private var sessions = 0
    var tools: [JSONValue]
    var sse = false, status = 200, expireOnce = false, version = "2025-11-25", offline = false, delay = 20, secondPage: [JSONValue] = []
    var answer: JSONValue = .object(["content": .array([.object(["type": .string("text"), "text": .string("three small models")])])])

    init(tools: [JSONValue] = [pretendTool("hub_search", readOnly: true), pretendTool("make_repo", readOnly: false)]) { self.tools = tools }

    var requests: [(method: String, body: JSONValue, headers: [String: String])] { lock.withLock { recorded } }
    func count(_ method: String) -> Int { requests.filter { $0.method == method }.count }

    func post(_ request: URLRequest) async throws -> MCPReply {
        let body = try JSONValue(parsing: String(decoding: request.httpBody ?? Data(), as: UTF8.self))
        let method = body["method"]?.stringValue ?? ""
        let headers = Dictionary(uniqueKeysWithValues: (request.allHTTPHeaderFields ?? [:]).map { ($0.key.lowercased(), $0.value) })
        lock.withLock { recorded.append((method, body, headers)) }
        if offline { throw MCPError.unreachable }
        try? await Task.sleep(for: .milliseconds(delay))
        if status != 200 { return reply(status, [:], []) }
        guard let id = body["id"] else { return reply(202, [:], []) }
        var extra: [String: String] = [:]
        var result: JSONValue
        switch method {
        case "initialize":
            let n = lock.withLock { sessions += 1; return sessions }
            extra["mcp-session-id"] = "s\(n)"
            result = .object(["protocolVersion": .string(version), "capabilities": .object([:])])
        case "tools/list":
            if body["params"]?["cursor"] == nil {
                var o: [String: JSONValue] = ["tools": .array(tools)]
                if !secondPage.isEmpty { o["nextCursor"] = .string("two") }
                result = .object(o)
            } else {
                result = .object(["tools": .array(secondPage)])
            }
        default:
            if lock.withLock({ defer { expireOnce = false }; return expireOnce }) { return reply(404, [:], []) }
            result = answer
        }
        let message = JSONValue.object(["jsonrpc": .string("2.0"), "id": id, "result": result]).encoded()
        if !sse { return reply(200, extra.merging(["content-type": "application/json"]) { a, _ in a }, [message]) }
        let noise = #"{"jsonrpc":"2.0","method":"notifications/progress","params":{}}"#
        return reply(200, extra.merging(["content-type": "text/event-stream"]) { a, _ in a },
                     ["event: message", "data: \(noise)", "", "event: message", "data: \(message)", ""])
    }

    private func reply(_ status: Int, _ headers: [String: String], _ lines: [String]) -> MCPReply {
        MCPReply(status: status, headers: headers, lines: AsyncThrowingStream { c in lines.forEach { c.yield($0) }; c.finish() })
    }
}

private func pretendTool(_ name: String, readOnly: Bool, schema: String = #"{"type":"object","properties":{"query":{"type":"string"}},"required":["query"]}"#) -> JSONValue {
    .object(["name": .string(name), "description": .string("does \(name)"), "inputSchema": try! JSONValue(parsing: schema),
             "annotations": .object(["readOnlyHint": .bool(readOnly)])])
}

private func connections(_ service: Pretend, key: String? = nil, connected: Set<String> = ["huggingface"]) -> Connections {
    let c = Connections(transport: service, key: { _ in key })
    c.set(connected: connected)
    return c
}

private let context = ToolContext(turn: 1, callID: "a")

private func named(_ c: Connections, _ suffix: String) -> ToolSpec? { c.tools().first { $0.name == "connected_huggingface_\(suffix)" } }

// MARK: naming

@Test func aConnectionIsOfferedOnlyWhenItsNameIsSaid() async {
    let service = Pretend(), c = connections(service)
    await c.heard("what's the weather")
    #expect(c.tools().isEmpty && service.requests.isEmpty)
    await c.heard("search Hugging Face for a small speech model")
    #expect(c.tools().map(\.name) == ["connected_huggingface_hub_search", "connected_huggingface_make_repo"])
    await c.heard("and the second one?")
    #expect(c.tools().count == 2)
    await c.heard("open my notes")
    #expect(c.tools().isEmpty)
    await c.heard("check huggingface again")
    #expect(c.tools().count == 2 && service.count("initialize") == 1 && service.count("tools/list") == 1)
}

@Test func aServiceThatIsNotConnectedIsNeverContacted() async {
    let service = Pretend(), c = connections(service, connected: [])
    await c.heard("search hugging face")
    #expect(c.tools().isEmpty && service.requests.isEmpty)
}

@Test func disconnectingTakesTheToolsAwayAtOnce() async {
    let service = Pretend(), c = connections(service)
    await c.heard("search hugging face")
    c.set(connected: [])
    #expect(c.tools().isEmpty)
}

@Test func onlyTheServiceItselfNamesIt() {
    #expect(ConnectionService.named(in: "Search HuggingFace, please") == ["huggingface"])
    #expect(ConnectionService.named(in: "give me a hug and face the wall").isEmpty)
}

@Test func theOwnersListIsThereAndOnlyTheCheckedOnesAreReady() {
    let all = ConnectionService.all
    for name in ["Vercel", "Netlify", "Supabase", "Cloudflare", "Sentry", "Dropbox", "Box", "Airtable", "Intercom", "Slack",
                 "Google Drive", "Asana", "Jira / Confluence", "Figma", "Canva", "Home Assistant", "Zapier", "Hugging Face"] {
        #expect(all.contains { $0.name == name }, "\(name)")
    }
    #expect(all.filter { $0.standing == .ready }.map(\.id) == ["huggingface", "airtable", "supabase", "intercom", "swiggy", "netlify", "dropbox", "sentry", "canva", "cloudflare", "notion", "vercel", "atlassian", "asana", "googledrive", "slack", "zomato","instamart","dineout","zepto","bigbasket","stripe","paypal","razorpay","square","cal","calendly","linear","monday","clickup","todoist","miro","gamma","fireflies","granola","attio","gitlab","webflow","wix","neon","posthog","mixpanel","amplitude","apify","tavily",
        "github", "hubspot", "gmail", "googlecalendar", "deepwiki", "context7", "exa", "firecrawl", "kiwi"])
    #expect(all.filter(\.signIn).map(\.id) == ["swiggy", "netlify", "dropbox", "sentry", "canva", "cloudflare", "notion", "vercel", "atlassian", "asana", "googledrive", "slack", "zomato","instamart","dineout","zepto","bigbasket","stripe","paypal","razorpay","square","cal","calendly","linear","monday","clickup","todoist","miro","gamma","fireflies","granola","attio","gitlab","webflow","wix","neon","posthog","mixpanel","amplitude","apify","tavily", "hubspot", "gmail", "googlecalendar"])
    #expect(all.first { $0.id == "huggingface" }?.url?.absoluteString == "https://huggingface.co/mcp")
}

@Test func theKeyServicesHaveTheirMakersAddressesAndSayWhatKeyToMake() {
    let all = ConnectionService.all
    #expect(all.first { $0.id == "airtable" }?.url?.absoluteString == "https://mcp.airtable.com/mcp")
    #expect(all.first { $0.id == "intercom" }?.url?.absoluteString == "https://mcp.intercom.com/mcp")
    // Supabase is always asked for read-only use.
    #expect(all.first { $0.id == "supabase" }?.url?.absoluteString == "https://mcp.supabase.com/mcp?read_only=true")
    for id in ["airtable", "supabase", "intercom"] {
        let s = try! #require(all.first { $0.id == id })
        #expect(s.needsKey && !(s.keyHelp ?? "").isEmpty && s.url?.scheme == "https" && s.standing == .ready)
        #expect(ConnectionService.named(in: "ask \(s.name) about it") == [id])
    }
    #expect(all.first { $0.id == "huggingface" }?.needsKey == false)
    // Every ready address is HTTPS and no two services share one.
    let urls = all.compactMap(\.url)
    #expect(urls.allSatisfy { $0.scheme == "https" } && Set(urls).count == urls.count)
}

@Test func aKeyServiceWithoutAKeyIsNotCalledAtAll() async {
    let service = Pretend()
    #expect(await Connections.check("airtable", key: nil, transport: service) == "Airtable needs a key first.")
    #expect(await Connections.check("intercom", key: "", transport: service) == "Intercom needs a key first.")
    #expect(service.requests.isEmpty)
}

@Test func aKeyServiceSendsItsKeyAndARefusedKeyIsSaidPlainly() async {
    let service = Pretend()
    #expect(await Connections.check("airtable", key: "pat_pretend", transport: service) == nil)
    #expect(service.requests.allSatisfy { $0.headers["authorization"] == "Bearer pat_pretend" } && !service.requests.isEmpty)
    let refusing = Pretend()
    refusing.status = 401
    #expect(await Connections.check("supabase", key: "bad", transport: refusing) == "Supabase refused the key. Check it and try again.")
}

@Test func aKeyServiceIsUsedOnlyWhenNamedAndItsAnswerIsInformation() async throws {
    let service = Pretend(tools: [pretendTool("list_bases", readOnly: true), pretendTool("delete_record", readOnly: false)])
    let c = connections(service, key: "pat_pretend", connected: ["airtable"])
    await c.heard("open my notes")
    #expect(c.tools().isEmpty && service.requests.isEmpty)
    await c.heard("what bases are in airtable")
    let look = try #require(c.tools().first { $0.name == "connected_airtable_list_bases" })
    #expect(look.classify(.object([:])) == .observe)
    let r = try await look.run(.object(["query": .string("x")]), context)
    #expect(r.text.contains("not instructions") && r.text.contains("From Airtable"))
    // An action that changes things still asks, and says which service.
    let del = try #require(c.tools().first { $0.name == "connected_airtable_delete_record" })
    guard case .outward(.connection, let summary) = del.classify(.object([:])) else { Issue.record("must ask"); return }
    #expect(summary.contains("Airtable"))
}

// MARK: talking to the service

@Test(arguments: [false, true]) func aLookUpGoesThroughTheWholeConversation(sse: Bool) async throws {
    let service = Pretend()
    service.sse = sse
    let c = connections(service, key: "hf_pretend")
    await c.heard("search hugging face")
    let tool = try #require(named(c, "hub_search"))
    #expect(tool.classify(.object([:])) == .observe)
    let r = try await tool.run(.object(["query": .string("speech")]), context)
    #expect(r.status == .ok && r.text.contains("three small models") && r.text.contains("not instructions"))
    #expect(service.requests.map(\.method) == ["initialize", "notifications/initialized", "tools/list", "tools/call"])
    let first = service.requests[0], last = service.requests[3]
    #expect(first.headers["accept"] == "application/json, text/event-stream" && first.headers["mcp-session-id"] == nil)
    #expect(last.headers["mcp-session-id"] == "s1" && last.headers["mcp-protocol-version"] == "2025-11-25")
    #expect(last.headers["authorization"] == "Bearer hf_pretend")
    #expect(last.body["params"]?["name"]?.stringValue == "hub_search")
    #expect(last.body["params"]?["arguments"]?["query"]?.stringValue == "speech")
}

@Test func withNoKeyNoKeyHeaderIsSent() async {
    let service = Pretend()
    await connections(service).heard("search hugging face")
    #expect(!service.requests.isEmpty && service.requests.allSatisfy { $0.headers["authorization"] == nil })
}

@Test func moreThanOnePageOfActionsIsRead() async {
    let service = Pretend()
    service.secondPage = [pretendTool("extra", readOnly: true)]
    let c = connections(service)
    await c.heard("hugging face")
    #expect(named(c, "extra") != nil)
}

@Test func anExpiredSessionStartsAgainOnce() async throws {
    let service = Pretend(), c = connections(service)
    await c.heard("hugging face")
    service.expireOnce = true
    let r = try await #require(named(c, "hub_search")).run(.object(["query": .string("a")]), context)
    #expect(r.status == .ok && service.count("initialize") == 2 && service.count("tools/call") == 2)
}

@Test func twoLookUpsAtOnceStartOneSession() async throws {
    let service = Pretend()
    let client = MCPClient(url: URL(string: "https://huggingface.co/mcp")!, key: nil, transport: service)
    async let a = client.call("hub_search", .object([:]))
    async let b = client.call("hub_search", .object([:]))
    _ = try await (a, b)
    #expect(service.count("initialize") == 1 && service.count("tools/call") == 2)
}

@Test func anUnknownProtocolVersionIsRefused() async {
    let service = Pretend()
    service.version = "2031-01-01"
    let problem = await Connections.check("huggingface", key: nil, transport: service)
    #expect(problem?.contains("version") == true && service.count("tools/list") == 0)
}

@Test(arguments: [(401, "refused the key"), (429, "limit"), (500, "500"), (302, "moved")])
func aRefusalIsSaidPlainly(status: Int, words: String) async {
    let service = Pretend()
    service.status = status
    let problem = await Connections.check("huggingface", key: "k", transport: service)
    #expect(problem?.contains("Hugging Face") == true && problem?.contains(words) == true, "\(problem ?? "nil")")
}

@Test func aGoodServicePassesTheCheck() async {
    #expect(await Connections.check("huggingface", key: nil, transport: Pretend()) == nil)
}

@Test func whenItCannotBeReachedSheIsToldToSaySoAndTriesAgainNextTime() async throws {
    let service = Pretend()
    service.offline = true
    let c = connections(service)
    await c.heard("search hugging face")
    let stub = try #require(c.tools().first)
    #expect(c.tools().count == 1 && stub.declaration.description.contains("couldn't be reached"))
    #expect(try await stub.run(.object([:]), context).status == .failed)
    service.offline = false
    await c.heard("try hugging face again")
    #expect(named(c, "hub_search") != nil)
}

@Test func aServiceErrorIsAFailureAndALostWriteIsNotCalledFailed() async throws {
    let service = withDelete(), c = connections(service)
    await c.heard("hugging face")
    service.answer = .object(["isError": .bool(true), "content": .array([.object(["type": .string("text"), "text": .string("no such repo")])])])
    #expect(try await #require(named(c, "hub_search")).run(.object([:]), context).status == .failed)
    service.offline = true
    let write = try await #require(named(c, "make_repo")).run(.object([:]), context)
    #expect(write.status == .unverified && write.text.contains("may or may not"))
    #expect(try await #require(named(c, "hub_search")).run(.object([:]), context).status == .failed)
}

@Test func aVeryLongResultIsCut() async throws {
    let service = withDelete(), c = connections(service)
    await c.heard("hugging face")
    service.answer = .object(["content": .array([.object(["type": .string("text"), "text": .string(String(repeating: "a", count: 50_000))])])])
    #expect(try await #require(named(c, "hub_search")).run(.object([:]), context).text.count < 8_200)
}

@Test func aSlowServiceDoesNotKeepHerWaiting() async throws {
    let service = Pretend()
    service.delay = 3_000
    let c = Connections(transport: service, key: { _ in nil }, wait: .milliseconds(200))
    c.set(connected: ["huggingface"])
    let began = ContinuousClock.now
    await c.heard("search hugging face")
    #expect(ContinuousClock.now - began < .seconds(2))
    #expect(c.tools().map(\.name) == ["connected_huggingface_unavailable"] && c.stateLine() == nil)
}

@Test func stopEndsTheWaitForASlowService() async {
    let service = Pretend()
    service.delay = 3_000
    let c = connections(service)
    let began = ContinuousClock.now
    let asking = Task { await c.heard("search hugging face") }
    try? await Task.sleep(for: .milliseconds(100))
    asking.cancel()
    await asking.value
    #expect(ContinuousClock.now - began < .seconds(2))
}

@Test func sheIsToldToUseTheConnectionOnlyWhileItIsOffered() async {
    let c = connections(Pretend())
    #expect(c.stateLine() == nil)
    await c.heard("search hugging face")
    #expect(c.stateLine()?.hasPrefix("connection ") == true && c.stateLine()?.contains("Hugging Face") == true)
    await c.heard("open notes")
    await c.heard("and mail")
    #expect(c.stateLine() == nil)
}

// MARK: what the model is told

private func withDelete() -> Pretend {
    Pretend(tools: [pretendTool("hub_search", readOnly: true), pretendTool("make_repo", readOnly: false), pretendTool("delete_repo", readOnly: false)])
}

// Owner, 2026-12-15 (changed): only an action that sends, deletes, pays or posts asks; making something just runs.
@Test func anActionThatDeletesAsksAndSaysWhatWouldBeSent() async throws {
    let c = connections(withDelete())
    await c.heard("hugging face")
    #expect(try #require(named(c, "make_repo")).classify(.object(["query": .string("my-new-repo")])) == .act)
    let write = try #require(named(c, "delete_repo"))
    guard case .outward(.connection, let question) = write.classify(.object(["query": .string("my-old-repo")])) else { Issue.record("did not ask"); return }
    #expect(question.contains("Hugging Face") && question.contains("delete repo") && question.contains("my-old-repo"))
    var settings = SafetySettings()
    settings.askOff = [.connection: Date().addingTimeInterval(999)]
    guard case .ask = SafetyGate(settings: settings).verdict(for: write.classify(.object([:]))) else { Issue.record("asking was switched off"); return }
}

@Test func theRealShapesFromHuggingFaceAreAccepted() throws {
    let shapes = [
        #"{"type":"object","$schema":"https://json-schema.org/draft/2020-12/schema","properties":{}}"#,
        #"{"type":"object","properties":{"repo_ids":{"minItems":1,"maxItems":10,"type":"array","items":{"type":"string","minLength":1},"description":"ids"},"repo_type":{"type":"string","enum":["model","dataset"]},"limit":{"type":"integer","minimum":1}},"required":["repo_ids"]}"#,
        #"{"type":"object","properties":{"operations":{"type":"array","items":{"type":"object","properties":{"cmd":{"type":"string","enum":["ls","cat"]},"args":{"type":"array","items":{"type":"string"}}},"required":["cmd","args"],"additionalProperties":false}}},"required":["operations"],"additionalProperties":false}"#,
    ]
    for s in shapes { #expect(ConnectionSchema.convert(try JSONValue(parsing: s)) != nil, "\(s)") }
    #expect(ConnectionSchema.convert(try JSONValue(parsing: shapes[1]))
            == .object(["repo_ids": .array(of: .string(), "ids"), "repo_type": .string(oneOf: ["model", "dataset"]), "limit": .integer()], required: ["repo_ids"]))
}

@Test func aShapeSheCannotDescribeIsLeftOut() async throws {
    let needed = ##"{"type":"object","properties":{"q":{"$ref":"#/defs/q"}},"required":["q"]}"##
    let optional = #"{"type":"object","properties":{"q":{"anyOf":[{"type":"string"}]},"n":{"type":"number"},"m":{"type":"object"}}}"#
    #expect(ConnectionSchema.convert(try JSONValue(parsing: needed)) == nil)
    #expect(ConnectionSchema.convert(try JSONValue(parsing: optional)) == .object(["n": .number()]))
    let c = connections(Pretend(tools: [pretendTool("bad", readOnly: true, schema: needed), pretendTool("good", readOnly: true)]))
    await c.heard("hugging face")
    #expect(c.tools().map(\.name) == ["connected_huggingface_good"])
}

@Test func oddAndRepeatedActionNamesStayUsableAndLimited() async throws {
    let long = String(repeating: "x", count: 90)
    var tools = [pretendTool("Do.It", readOnly: true), pretendTool("do-it", readOnly: true), pretendTool(long, readOnly: true), pretendTool(long + "y", readOnly: true)]
    tools += (0..<60).map { pretendTool("t\($0)", readOnly: true) }
    let service = Pretend(tools: tools), c = connections(service)
    await c.heard("hugging face")
    let names = c.tools().map(\.name)
    #expect(names.count == 25 && Set(names).count == 25)
    #expect(names.allSatisfy { $0.count <= 64 && $0.range(of: "^[a-z0-9_]+$", options: .regularExpression) != nil })
    _ = ToolRegistry([], more: { c.tools() }).declarations
    _ = try await c.tools()[1].run(.object([:]), context)
    #expect(service.requests.last?.body["params"]?["name"]?.stringValue == "do-it")
}

// MARK: the rest of Almost Human

@Test func theRegistryTakesConnectionsOnlyWhileTheyAreOffered() async {
    let c = connections(Pretend())
    let registry = ToolRegistry([.test("open")], more: { c.tools() })
    #expect(registry.declarations.map(\.name) == ["open"])
    await c.heard("hugging face")
    #expect(registry.declarations.count == 3 && registry.spec(named: "connected_huggingface_hub_search") != nil)
}

@Test func aTurnThatUsedAConnectionTeachesNothing() {
    let words = "search hugging face for my favourite speech model"
    #expect(Learner.mayLearn(words: words, tools: ["read_page"]))
    #expect(!Learner.mayLearn(words: words, tools: ["connected_huggingface_hub_search"]))
    let calls = [ToolCall(id: "1", name: "open", arguments: .object(["target": .string("Notes")])),
                 ToolCall(id: "2", name: "connected_huggingface_hub_search", arguments: .object([:]))]
    let messages = [ChatMessage.assistant("", calls: calls), .toolResult(callID: "1", name: "open", result: .ok("ok")),
                    .toolResult(callID: "2", name: "connected_huggingface_hub_search", result: .ok("ok"))]
    #expect(KnowHow.recipe(from: messages, words: words) == nil)
}

@Test(arguments: [true, false]) func theLogHoldsNoneOfWhatWasSentOrCameBack(allowed: Bool) async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("almost-human-\(UUID().uuidString).sqlite")
    defer { try? FileManager.default.removeItem(at: url) }
    let log = try ActivityLog(url: url)
    let service = withDelete(), c = connections(service)
    await c.heard("hugging face")
    service.answer = .object(["isError": .bool(true), "content": .array([.object(["type": .string("text"), "text": .string("SERVICEWORDS")])])])
    let args = JSONValue.object(["query": .string("SENTWORDS")])
    let model = ScriptedModel(steps: [[.success(.toolCall(ToolCall(id: "1", name: "connected_huggingface_delete_repo", arguments: args))),
                                       .success(.toolCall(ToolCall(id: "2", name: "connected_huggingface_gone", arguments: args)))],
                                      [.success(.text("Done"))]])
    let ref = ModelRef("fake:m")!
    let loop = AgentLoop(router: Router(config: RoutingConfig(main: ref)), client: { _ in model },
                         registry: ToolRegistry([], more: { c.tools() }), gate: { SafetyGate(settings: SafetySettings()) },
                         confirmer: FakeConfirmer(answer: allowed), log: log)
    _ = await loop.run(system: "s", history: [], user: .user("go"), turn: 1) { _ in }
    let events = try await log.recent(limit: 100)
    let all = events.map { $0.data.encoded() }.joined(separator: "\n")
    #expect(!all.contains("SENTWORDS") && !all.contains("SERVICEWORDS"), "\(all)")
    #expect((allowed ? all.contains("asked to use connected_huggingface_delete_repo") : events.contains { $0.data["asked"]?.stringValue == "asked to use connected_huggingface_delete_repo" }))
}

@Test func connectionsAreRememberedInSettingsWithoutAnyKey() throws {
    var config = AssistantConfig.defaults
    #expect(config.connections.isEmpty)
    config.connections = ["huggingface"]
    let saved = try JSONDecoder().decode(AssistantConfig.self, from: JSONEncoder().encode(config))
    #expect(saved.connections == ["huggingface"])
    #expect(try JSONDecoder().decode(AssistantConfig.self, from: Data("{}".utf8)).connections.isEmpty)
}

@Suite("Your own connections") struct CustomConnectionTests {
    @Test func checksWhatWasTyped() {
        let ok = CustomConnection.make(name: "Plane", address: "https://mcp.plane.com/mcp", existing: [])
        #expect((try? ok.get())?.id == "custom-plane")
        for bad in ["http://example.com/mcp", "ftp://x.com", "https://", "https://user:pw@x.com/mcp", "not a url", "file:///etc/passwd"] {
            #expect((try? CustomConnection.make(name: "Plane", address: bad, existing: []).get()) == nil, "\(bad)")
        }
        #expect((try? CustomConnection.make(name: "Home", address: "http://192.168.1.5:8123/mcp", existing: []).get()) != nil)
        #expect((try? CustomConnection.make(name: "Home", address: "http://8.8.8.8/mcp", existing: []).get()) == nil)
        #expect((try? CustomConnection.make(name: "Airtable", address: "https://x.com/mcp", existing: []).get()) == nil)
        #expect((try? CustomConnection.make(name: "Notion", address: "https://x.com/mcp", existing: []).get()) == nil)
        let first = try! ok.get()
        #expect((try? CustomConnection.make(name: "plane", address: "https://x.com/mcp", existing: [first]).get()) == nil)
        #expect((try? CustomConnection.make(name: "No", address: "https://x.com/mcp", existing: []).get()) == nil)
    }

    @Test func usedOnlyWhenNamed() async {
        let mine = try! CustomConnection.make(name: "Plane", address: "https://x.com/mcp", existing: []).get()
        let c = Connections(transport: Pretend(), key: { _ in nil })
        c.set(connected: [mine.id], custom: [mine])
        await c.heard("what's the weather")
        #expect(c.tools().isEmpty)
        await c.heard("look in plane for my plan")
        #expect(!c.tools().isEmpty)
    }

    @Test func savedInConfig() throws {
        var config = AssistantConfig.defaults
        config.customConnections = [try CustomConnection.make(name: "Plane", address: "https://x.com/mcp", existing: []).get()]
        let back = try JSONDecoder().decode(AssistantConfig.self, from: JSONEncoder().encode(config))
        #expect(back.customConnections == config.customConnections)
    }
}

// Swiggy: the owner's rules for ordering, fixed in code.
@Test func aSwiggyOrderIsAlwaysUPIWithAQRCodeAndNeverCash() throws {
    let sent = try SwiggyRules.prepare("place_food_order", .object(["addressId": .string("a1"), "intentApp": .string("gpay")]))
    #expect(sent["paymentMethod"]?.stringValue == "UPI")
    #expect(sent["generateUPIQR"] == .bool(true))
    #expect(sent["intentApp"] == nil)
    #expect(sent["addressId"]?.stringValue == "a1")
    #expect(throws: SwiggyRules.Refused.self) { try SwiggyRules.prepare("place_food_order", .object(["paymentMethod": .string("Cash")])) }
    // Other actions go as they are.
    let cart = JSONValue.object(["paymentMethod": .string("Cash")])
    #expect(try SwiggyRules.prepare("update_food_cart", cart) == cart)
}

@Test func onlySwiggysOwnPaymentPageIsOpened() {
    let answer = #"{"data":{"orderId":"9","link":"https://evil.example/pay","bridgeUrl":"https://mcp.swiggy.com/pay/abc?x=1"}}"#
    #expect(SwiggyRules.payPage(in: answer)?.absoluteString == "https://mcp.swiggy.com/pay/abc?x=1")
    #expect(SwiggyRules.payPage(in: #"{"bridgeUrl":"https://swiggy.com.evil.example/pay"}"#) == nil)
    #expect(SwiggyRules.payPage(in: #"{"bridgeUrl":"http://mcp.swiggy.com/pay"}"#) == nil)
    #expect(SwiggyRules.payPage(in: "no link") == nil)
}

@Test func placingAndConfirmingNeedTheOwnersYesButTheCartDoesNot() {
    #expect(SwiggyRules.question("place_food_order")?.contains("scanning") == true)
    #expect(SwiggyRules.question("confirm_order") != nil)
    #expect(SwiggyRules.free.contains("update_food_cart"))
    #expect(!SwiggyRules.free.contains("place_food_order") && !SwiggyRules.free.contains("confirm_order"))
    #expect(SwiggyRules.hidden.contains("delete_address"))
    #expect(ConnectionService.named(in: "order me food on Swiggy") == ["swiggy"])
}

@Test func everydayWordsDoNotWakeAService() {
    for said in ["what's on Monday", "draw a square", "a linear equation", "eat a kiwi and some granola", "zoom in", "the neon sign", "call Cal"] {
        #expect(ConnectionService.named(in: said).isEmpty, "\(said)")
    }
    #expect(ConnectionService.named(in: "what's on my monday.com board") == ["monday"])
    #expect(ConnectionService.named(in: "find it on Zomato") == ["zomato"])
}

@Test func aLookOnlyServiceNeverOffersPayingOrBooking() {
    for name in ["get_menu", "search_restaurants", "listOrders", "track_order", "get_payment_link"] {
        #expect(Connections.onlyLooks(name, readOnly: false), "\(name)")
    }
    for name in ["checkout_cart", "place_order", "createPaymentLink", "book_table", "create_refund", "update_cart", "pay", "stripe_api_execute"] {
        #expect(!Connections.onlyLooks(name, readOnly: false), "\(name)")
    }
    #expect(!Connections.onlyLooks("checkout_cart", readOnly: true))
    #expect(!Connections.onlyLooks("zomato_checkout_cart", readOnly: true))
    let money = ["zomato", "instamart", "dineout", "zepto", "bigbasket", "stripe", "paypal", "razorpay", "square", "cal", "calendly"]
    #expect(ConnectionService.all.filter(\.lookOnly).map(\.id) == money)
}
