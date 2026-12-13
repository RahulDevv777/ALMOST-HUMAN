import Foundation
import Testing
@testable import AlmostHumanCore

/// Says "too fast" the first time each question is asked, then answers it.
private final class Limited: ModelClient, @unchecked Sendable {
    let providerID = "x"
    private var asked = 0
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        asked += 1
        let first = asked % 2 == 1, tools = !request.tools.isEmpty
        return AsyncThrowingStream { c in
            if first { return c.finish(throwing: ProviderError.rateLimited(retryAfter: 2)) }
            c.yield(tools ? .toolCall(ToolCall(id: "1", name: "probe_add", arguments: .object(["a": .number(2), "b": .number(3)])))
                          : .text("Red"))
            c.finish()
        }
    }
}

@Test func aSpeedLimitIsWaitedOutNotCountedAgainstTheModel() async {
    let r = await ModelProbe.run(Limited(), model: "m") { _ in }
    #expect(r.toolCalls && r.images && r.error == nil)
}

@Test func theTestPictureIsBigEnoughForEveryService() {
    // Width and height sit at bytes 16 to 23 of a PNG.
    let b = [UInt8](ModelProbe.redSquare)
    func number(_ i: Int) -> Int { b[i..<i + 4].reduce(0) { $0 << 8 | Int($1) } }
    #expect(number(16) >= 32 && number(20) >= 32)
}
