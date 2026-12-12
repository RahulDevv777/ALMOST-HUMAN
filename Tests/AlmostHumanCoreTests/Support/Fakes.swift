import Foundation
@testable import AlmostHumanCore

extension ToolSpec {
    /// A harmless observe tool for tests: empty schema, returns "ok".
    static func test(_ name: String, unavailable: String? = nil) -> ToolSpec {
        ToolSpec(
            declaration: ToolDeclaration(name: name, description: "test tool", parameters: .object([:])),
            classify: { _ in .observe },
            run: { _, _ in .ok("ok") },
            unavailableReason: { unavailable }
        )
    }
}

/// Answers every confirmation the same way and remembers the questions.
final class FakeConfirmer: Confirmer, @unchecked Sendable {
    private let lock = NSLock()
    private let answer: Bool
    private var questions: [String] = []
    init(answer: Bool) { self.answer = answer }
    var asked: [String] { lock.withLock { questions } }
    func confirm(_ question: String) async -> Bool { lock.withLock { questions.append(question) }; return answer }
}

/// Plays back fixed response lines and records the requests it was given.
final class FakeTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private let lineList: [String]
    private let error: ProviderError?
    private var recorded: [URLRequest] = []

    init(lines: [String] = [], error: ProviderError? = nil) { self.lineList = lines; self.error = error }

    var requests: [URLRequest] { lock.withLock { recorded } }

    func lines(_ request: URLRequest) async throws -> AsyncThrowingStream<String, Error> {
        lock.withLock { recorded.append(request) }
        if let error { throw error }
        let list = lineList
        return AsyncThrowingStream { c in list.forEach { c.yield($0) }; c.finish() }
    }
}

/// A model that plays one scripted step per `stream` call. A `.failure` throws at that point in the step.
final class ScriptedModel: ModelClient, @unchecked Sendable {
    let providerID: String
    private let lock = NSLock()
    private var steps: [[Result<ModelEvent, ProviderError>]]
    private var recorded: [ModelRequest] = []

    init(id: String = "fake", steps: [[Result<ModelEvent, ProviderError>]]) { self.providerID = id; self.steps = steps }

    var requests: [ModelRequest] { lock.withLock { recorded } }

    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        let step: [Result<ModelEvent, ProviderError>] = lock.withLock {
            recorded.append(request)
            return steps.isEmpty ? [.success(.text("(script ended)"))] : steps.removeFirst()
        }
        return AsyncThrowingStream { c in
            for item in step {
                switch item {
                case .success(let e): c.yield(e)
                case .failure(let e): c.finish(throwing: e); return
                }
            }
            c.finish()
        }
    }
}
