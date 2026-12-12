import Foundation

/// Sends a request and yields the response body line by line. Non-2xx answers throw `ProviderError`.
public protocol HTTPTransport: Sendable {
    func lines(_ request: URLRequest) async throws -> AsyncThrowingStream<String, Error>
}

public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession
    public init(session: URLSession = .shared) { self.session = session }

    public func lines(_ request: URLRequest) async throws -> AsyncThrowingStream<String, Error> {
        let bytes: URLSession.AsyncBytes, response: URLResponse
        do { (bytes, response) = try await session.bytes(for: request) }
        catch let e as URLError { throw ProviderError.network(e.localizedDescription) }

        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            var data = Data()
            for try await b in bytes { data.append(b); if data.count >= 65_536 { break } }
            var headers: [String: String] = [:]
            for (k, v) in http?.allHeaderFields ?? [:] { headers["\(k)"] = "\(v)" }
            throw ProviderError.classify(status: status, headers: headers, body: String(decoding: data, as: UTF8.self))
        }
        let body = bytes
        return AsyncThrowingStream { cont in
            let task = Task {
                do {
                    for try await line in body.lines { cont.yield(line) }
                    cont.finish()
                } catch let e as URLError {
                    cont.finish(throwing: ProviderError.network(e.localizedDescription))
                } catch {
                    cont.finish(throwing: error)
                }
            }
            cont.onTermination = { _ in task.cancel() }
        }
    }
}

/// Server-sent events: the JSON payload of a `data:` line.
public enum SSE {
    public static func data(_ line: String) -> String? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        return payload.isEmpty || payload == "[DONE]" ? nil : payload
    }
}
