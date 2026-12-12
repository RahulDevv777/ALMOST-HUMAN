import Foundation
import AlmostHumanCore
import Network

/// Listens on this Mac only (127.0.0.1) for the browser coming back from a service's sign-in page.
public final class LoopbackReceiver: LoginReceiver, @unchecked Sendable {
    private let lock = NSLock()
    private var listener: NWListener?
    private var waiting: (state: String, done: CheckedContinuation<URL, Error>)?
    private var early: [URL] = []
    private let queue = DispatchQueue(label: "almosthuman.loopback")

    public init() {}

    public func start(port wanted: Int?) async throws -> Int {
        let params = NWParameters.tcp
        let at = wanted.flatMap { NWEndpoint.Port(rawValue: UInt16(clamping: $0)) } ?? .any
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: at)
        let l = try NWListener(using: params)
        l.newConnectionHandler = { [weak self] c in self?.handle(c) }
        let port: Int = try await withCheckedThrowingContinuation { cont in
            let gate = Gate()
            @Sendable func fire(_ r: Result<Int, Error>) { if gate.first() { cont.resume(with: r) } }
            l.stateUpdateHandler = { state in
                switch state {
                case .ready: fire(l.port.map { .success(Int($0.rawValue)) } ?? .failure(MCPError.unreachable))
                case .failed(let e): fire(.failure(e))
                case .cancelled: fire(.failure(MCPError.unreachable))
                default: break
                }
            }
            l.start(queue: queue)
        }
        lock.withLock { listener = l }
        return port
    }

    public func wait(state: String, timeout: Duration) async throws -> URL {
        try await withThrowingTaskGroup(of: URL.self) { g in
            g.addTask { [self] in
                try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
                        let match: URL? = lock.withLock {
                            if let i = early.firstIndex(where: { Self.state(of: $0) == state }) { return early.remove(at: i) }
                            waiting = (state, cont)
                            return nil
                        }
                        if let match { cont.resume(returning: match) }
                    }
                } onCancel: { self.cancelWaiting() }
            }
            g.addTask { try await Task.sleep(for: timeout); throw MCPError.said("sign-in took too long, so I stopped waiting.") }
            defer { g.cancelAll(); cancelWaiting() }
            return try await g.next()!
        }
    }

    public func stop() {
        let l = lock.withLock { defer { listener = nil }; return listener }
        l?.cancel()
        cancelWaiting()
    }

    private func cancelWaiting() {
        let w = lock.withLock { defer { waiting = nil }; return waiting }
        w?.done.resume(throwing: CancellationError())
    }

    private static func state(of url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value
    }

    private func handle(_ c: NWConnection) {
        c.start(queue: queue)
        c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, _, _ in
            guard let self, let data, let text = String(data: data, encoding: .utf8) else { c.cancel(); return }
            let first = text.split(separator: "\r\n", maxSplits: 1).first.map(String.init) ?? ""
            let parts = first.split(separator: " ")
            guard parts.count >= 2, parts[0] == "GET", let url = URL(string: "http://127.0.0.1" + parts[1]), url.path == "/callback" else {
                Self.reply(c, 404, "Not found.")
                return
            }
            let accepted: Bool = self.lock.withLock {
                guard let w = self.waiting, Self.state(of: url) == w.state else { return false }
                self.waiting = nil
                w.done.resume(returning: url)
                return true
            }
            if accepted { Self.reply(c, 200, "You're signed in. You can close this tab and go back to Almost Human.") }
            else { Self.reply(c, 400, "This sign-in didn't match. Go back to Almost Human and try again.") }
        }
    }

    private static func reply(_ c: NWConnection, _ status: Int, _ words: String) {
        let body = "<!doctype html><meta charset=utf-8><title>Almost Human</title><body style=\"font:16px -apple-system;margin:3em\">\(words)</body>"
        let head = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "No")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n"
        c.send(content: Data((head + body).utf8), completion: .contentProcessed { _ in c.cancel() })
    }
}

private final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var used = false
    /// True only for the first caller.
    func first() -> Bool { lock.withLock { defer { used = true }; return !used } }
}
