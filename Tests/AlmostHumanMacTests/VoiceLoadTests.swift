import Foundation
import Testing
@testable import AlmostHumanMac

private actor Loads {
    var count = 0, failFirst = false
    init(failFirst: Bool = false) { self.failFirst = failFirst }
    func load() async throws -> KokoroSynthesizer.Speak {
        count += 1
        let this = count
        try await Task.sleep(for: .milliseconds(100))
        if failFirst && this == 1 { throw MicError(errorDescription: "no net") }
        return { Data($0.utf8) }
    }
}

@Test func twoAskingAtOnceLoadTheVoiceOnce() async throws {
    let loads = Loads()
    let voice = KokoroSynthesizer(load: { try await loads.load() })
    async let a: Void = voice.prepare()
    async let b = voice.audio(for: "hello")
    _ = try await a
    let said = try await b
    #expect(said == Data("hello".utf8))
    #expect(await loads.count == 1)
}

@Test func aFailedLoadIsTriedAgain() async throws {
    let loads = Loads(failFirst: true)
    let voice = KokoroSynthesizer(load: { try await loads.load() })
    await #expect(throws: (any Error).self) { try await voice.prepare() }
    #expect(try await voice.audio(for: "again") == Data("again".utf8))
    #expect(await loads.count == 2)
}
