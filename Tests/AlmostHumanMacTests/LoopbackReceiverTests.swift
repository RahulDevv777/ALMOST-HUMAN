import Foundation
import Testing
@testable import AlmostHumanMac

@Suite("Sign-in return address") struct LoopbackReceiverTests {
    private func get(_ port: Int, _ path: String) async -> Int {
        var r = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
        r.timeoutInterval = 5
        return ((try? await URLSession(configuration: .ephemeral).data(for: r))?.1 as? HTTPURLResponse)?.statusCode ?? 0
    }

    @Test func acceptsOnlyTheRightStateOnThisMac() async throws {
        let rx = LoopbackReceiver()
        let port = try await rx.start(port: nil)
        #expect(port > 0)
        async let back = rx.wait(state: "good", timeout: .seconds(10))
        try await Task.sleep(for: .milliseconds(200))
        #expect(await get(port, "/favicon.ico") == 404)
        #expect(await get(port, "/callback?code=x&state=bad") == 400)
        #expect(await get(port, "/callback?code=yes&state=good") == 200)
        let url = try await back
        #expect(url.query?.contains("code=yes") == true)
        rx.stop()
    }

    @Test func givesUpWhenNobodyComes() async throws {
        let rx = LoopbackReceiver()
        _ = try await rx.start(port: nil)
        await #expect(throws: Error.self) { _ = try await rx.wait(state: "s", timeout: .milliseconds(200)) }
        rx.stop()
    }

    @Test func stoppingEndsTheWait() async throws {
        let rx = LoopbackReceiver()
        _ = try await rx.start(port: nil)
        let t = Task { try await rx.wait(state: "s", timeout: .seconds(30)) }
        try await Task.sleep(for: .milliseconds(200))
        rx.stop()
        await #expect(throws: Error.self) { _ = try await t.value }
    }
}
