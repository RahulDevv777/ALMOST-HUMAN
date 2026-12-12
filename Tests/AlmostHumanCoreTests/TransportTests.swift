import Foundation
import Testing
@testable import AlmostHumanCore

@Test func classifiesProviderErrors() {
    #expect(ProviderError.classify(status: 429, headers: ["Retry-After": "12"], body: "") == .rateLimited(retryAfter: 12))
    #expect(ProviderError.classify(status: 429, headers: [:], body: #"{"retryDelay": "17s"}"#) == .rateLimited(retryAfter: 17))
    #expect(ProviderError.classify(status: 400, headers: [:], body: "API key not valid. Please pass a valid API key.")
        == .auth("API key not valid. Please pass a valid API key."))
    #expect(ProviderError.classify(status: 503, headers: [:], body: "overloaded").isTransient)
}

@Test func sseData() {
    #expect(SSE.data(#"data: {"a":1}"#) == #"{"a":1}"#)
    #expect(SSE.data("data: [DONE]") == nil)
    #expect(SSE.data(": keep-alive") == nil)
}

@Test func toolResultMessageMarksUnverified() {
    let m = ChatMessage.toolResult(callID: "c1", name: "open", result: .unverified("opened, could not confirm"))
    #expect(m.isError && m.parts == [.text("[unverified] opened, could not confirm")])
}
