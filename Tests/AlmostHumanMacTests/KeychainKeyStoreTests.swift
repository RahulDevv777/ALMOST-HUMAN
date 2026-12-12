import Foundation
import Testing
@testable import AlmostHumanMac

@Test func saveReadDelete() throws {
    let store = KeychainKeyStore(service: "ai.almosthuman.tests.\(UUID().uuidString)")
    #expect(store.key(for: "nvidia") == nil)
    try store.save("nvapi-123456789", for: "nvidia")
    #expect(store.key(for: "nvidia") == "nvapi-123456789")
    try store.save("nvapi-replaced", for: "nvidia")
    #expect(store.key(for: "nvidia") == "nvapi-replaced")
    try store.delete(for: "nvidia")
    #expect(store.key(for: "nvidia") == nil)
}

@Test func lastFourMasks() {
    #expect(KeychainKeyStore.lastFour("nvapi-123456789") == "••••6789")
    #expect(KeychainKeyStore.lastFour("ab") == "••••")
}
