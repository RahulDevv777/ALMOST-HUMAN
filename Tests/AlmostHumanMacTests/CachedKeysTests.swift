import Foundation
import Testing
@testable import AlmostHumanMac

private final class FlakyStore: SavedKeys, @unchecked Sendable {
    var answers: [String?]
    var reads = 0
    init(_ answers: [String?]) { self.answers = answers }
    func key(for providerID: String) -> String? { reads += 1; return answers.isEmpty ? nil : answers.removeFirst() }
    func save(_ key: String, for providerID: String) throws {}
    func delete(for providerID: String) throws {}
}

private final class Clock: @unchecked Sendable { var at = Date(timeIntervalSince1970: 1000) }

// BUG-31: one failed read said "key missing" until she was quit and reopened.
@Test func aFailedReadIsTriedAgainAfterAWhileNotAtOnce() {
    let store = FlakyStore([nil, "test-key"]), clock = Clock()
    let keys = CachedKeys(store, now: { clock.at })
    #expect(keys.key(for: "nvidia") == nil)
    // At once again would mean a Keychain question on every redraw, if macOS were asking one.
    clock.at += 29
    #expect(keys.key(for: "nvidia") == nil && store.reads == 1)
    clock.at += 2
    #expect(keys.key(for: "nvidia") == "test-key")
    clock.at += 3600
    #expect(keys.key(for: "nvidia") == "test-key" && store.reads == 2)
}

@Test func savingAndRemovingStillTakeEffectAtOnce() throws {
    let store = FlakyStore([])
    let keys = CachedKeys(store)
    #expect(keys.key(for: "nvidia") == nil)
    try keys.save("new-key", for: "nvidia")
    #expect(keys.key(for: "nvidia") == "new-key" && store.reads == 1)
    try keys.delete(for: "nvidia")
    #expect(keys.key(for: "nvidia") == nil && store.reads == 2)
}

/// A Keychain whose read waits, as it does behind a password box.
private final class Waiting: SavedKeys, @unchecked Sendable {
    let gate = DispatchSemaphore(value: 0)
    private let lock = NSLock(); private var n = 0
    var reads: Int { lock.withLock { n } }
    func key(for providerID: String) -> String? { lock.withLock { n += 1 }; _ = gate.wait(timeout: .now() + 5); return "k" }
    func save(_ key: String, for providerID: String) throws {}
    func delete(for providerID: String) throws {}
}

@Test func twoAskersOpenOnlyOneBox() async {
    let store = Waiting(), keys = CachedKeys(store)
    async let a = Task.detached { keys.key(for: "nvidia") }.value
    async let b = Task.detached { keys.key(for: "nvidia") }.value
    try? await Task.sleep(for: .milliseconds(200))
    store.gate.signal(); store.gate.signal()
    #expect(await [a, b] == ["k", "k"])
    #expect(store.reads == 1)
}

@Test @MainActor func theLaunchCheckLeavesTheMainThreadFree() async {
    let store = Waiting(), keys = CachedKeys(store)
    let check = Task { @MainActor in await keys.noneSaved(["nvidia", "gemini"]) }
    let began = Date()
    try? await Task.sleep(for: .milliseconds(200))
    // Reached while the read still waits: the main actor was not held.
    #expect(Date().timeIntervalSince(began) < 3 && store.reads == 1)
    store.gate.signal()
    #expect(await check.value == false)
}
