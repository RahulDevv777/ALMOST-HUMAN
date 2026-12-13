import Testing
@testable import AlmostHumanCore

private func fresh() -> RoutingConfig { AssistantConfig.defaults.routing }

@Test func aNewInstallHasNoBrain() {
    #expect(fresh().main == nil && fresh().fallbacks.isEmpty)
    var r = fresh()
    r.settle(keyed: [])
    #expect(r.main == nil)
}

@Test func theKeyGivenPicksTheBrain() {
    for provider in ["gemini", "nvidia"] {
        var r = fresh()
        r.settle(keyed: [provider])
        #expect(r.main?.provider == provider)
        #expect(r.fallbacks.allSatisfy { $0.provider == provider })
    }
}

@Test func aBrainWhoseKeyIsGoneIsDropped() {
    var r = fresh()
    r.settle(keyed: ["nvidia"])
    r.settle(keyed: ["gemini"])
    #expect(r.main?.provider == "gemini" && r.fallbacks.isEmpty)
    r.settle(keyed: [])
    #expect(r.main == nil)
}

@Test func aBrainChosenElsewhereStays() {
    var r = fresh()
    r.main = ModelRef("openai:some-model")
    r.settle(keyed: ["nvidia"])
    #expect(r.main == ModelRef("openai:some-model"))
}
