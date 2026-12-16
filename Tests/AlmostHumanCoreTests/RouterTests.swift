import Foundation
import Testing
@testable import AlmostHumanCore

@Test func modelRefKeepsColonsInModel() {
    #expect(ModelRef("ollama:qwen3:4b")?.model == "qwen3:4b")
    #expect(ModelRef("ollama:qwen3:4b")?.description == "ollama:qwen3:4b")
    #expect(ModelRef("nocolon") == nil)
}

final class Clock: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 0)
}

@Test func localModeGoesFirstAndCooldownsMoveBack() async {
    let clock = Clock()
    let g = ModelRef("gemini:g")!, n = ModelRef("nvidia:n")!, l = ModelRef("ollama:l")!
    let r = Router(config: RoutingConfig(main: g, fallbacks: [n], local: l), now: { clock.now })
    // Online, the local brain is NOT a backup any more (owner, 2026-12-15: it is too weak for her work).
    #expect(await r.candidates(for: .main) == [g, n])
    await r.coolDown(g, seconds: 30)
    #expect(await r.candidates(for: .main) == [n, g])
    clock.now = Date(timeIntervalSince1970: 31)
    #expect(await r.candidates(for: .main) == [g, n])
    // Online, the small background job stays in the cloud: loading the local model on an 8 GB Mac froze it (2026-12-13).
    #expect(await r.candidates(for: .small) == [g, n])
    // Local mode: only the local brain, never online.
    await r.update(RoutingConfig(main: g, fallbacks: [n], local: l, localMode: true))
    #expect(await r.candidates(for: .main) == [l])
    #expect(await r.candidates(for: .small) == [l])
    // Local mode with no local brain chosen falls back to the usual order rather than leaving her with nothing.
    await r.update(RoutingConfig(main: g, fallbacks: [n], local: nil, localMode: true))
    #expect(await r.candidates(for: .main) == [g, n])
}

@Test func mainMustPassToolCheck() {
    let g = ModelRef("gemini:g")!
    #expect(RoutingConfig(main: g).problems(probes: [g: ProbeResult(streams: true, toolCalls: false, images: true, error: nil)]).count == 1)
    #expect(RoutingConfig(main: g).problems(probes: [:]).isEmpty)
    #expect(RoutingConfig().problems(probes: [:]).count == 1)
}

@Test func probeReadsToolCallAndImage() async {
    let m = ScriptedModel(steps: [
        [.success(.toolCall(ToolCall(id: "1", name: "probe_add", arguments: .object(["a": .number(2), "b": .number(3)]))))],
        [.success(.text("Red."))],
    ])
    #expect(await ModelProbe.run(m, model: "x") == ProbeResult(streams: true, toolCalls: true, images: true, error: nil))
    #expect(m.requests[0].tools.map(\.name) == ["probe_add"])
    #expect(m.requests[1].messages[0].images.count == 1)
}

@Test func probeRecordsFailure() async {
    let m = ScriptedModel(steps: [[.failure(.auth("bad key"))], [.success(.text("blue"))]])
    let r = await ModelProbe.run(m, model: "x")
    #expect(!r.toolCalls && !r.images && r.error != nil)
}

// A third brain (owner's idea, 2026-12-16): background work goes to a brain on another service first, so watches and
// jobs never use up the allowance the owner's own requests need. With no such brain, nothing changes.
@Test func backgroundWorkGoesToAnotherServiceFirst() async {
    let a = ModelRef("nvidia:a")!, b = ModelRef("nvidia:b")!, g = ModelRef("gemini:g")!
    #expect(await Router(config: RoutingConfig(main: a, fallbacks: [b, g])).candidates(for: .background) == [g, a, b])
    #expect(await Router(config: RoutingConfig(main: a, fallbacks: [b, g])).candidates(for: .main) == [a, b, g])
    #expect(await Router(config: RoutingConfig(main: a, fallbacks: [b])).candidates(for: .background) == [a, b])
}

// A Google key next to an NVIDIA brain becomes her third brain, without changing the first two.
@Test func aKeyForAnotherServiceAddsAThirdBrain() {
    var c = RoutingConfig(main: ModelRef("nvidia:minimaxai/minimax-m3.1-flash"), fallbacks: [ModelRef("nvidia:nvidia/nemotron-3.5-super-vl-120b-a12b")!])
    c.settle(keyed: ["nvidia"])
    #expect(c.fallbacks.count == 1)
    c.settle(keyed: ["nvidia", "gemini"])
    #expect(c.main?.provider == "nvidia" && c.fallbacks.map(\.provider) == ["nvidia", "gemini"])
    c.settle(keyed: ["nvidia", "gemini"])
    #expect(c.fallbacks.count == 2)
    c.settle(keyed: ["nvidia"])
    #expect(c.fallbacks.map(\.provider) == ["nvidia"])
}
