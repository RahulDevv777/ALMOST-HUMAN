import Foundation

/// A model provider. Streams text, tool calls and usage for one request.
public protocol ModelClient: Sendable {
    var providerID: String { get }
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error>
}

public enum ProviderError: Error, Sendable, Equatable, CustomStringConvertible {
    case rateLimited(retryAfter: Double?)
    case auth(String)
    case unavailable(String)
    case badRequest(String)
    case network(String)
    case malformed(String)

    /// Worth trying another model, or the same one later.
    public var isTransient: Bool {
        switch self {
        case .rateLimited, .unavailable, .network: return true
        default: return false
        }
    }

    public var description: String {
        switch self {
        case .rateLimited(let s): return "rate limited" + (s.map { ", retry in \(Int($0)) s" } ?? "")
        case .auth(let m): return "key problem: \(m)"
        case .unavailable(let m): return "service unavailable: \(m)"
        case .badRequest(let m): return "request rejected: \(m)"
        case .network(let m): return "network problem: \(m)"
        case .malformed(let m): return "unreadable reply: \(m)"
        }
    }

    public static func classify(status: Int, headers: [String: String], body: String) -> ProviderError {
        let short = String(body.prefix(300))
        if status == 429 || body.contains("RESOURCE_EXHAUSTED") {
            let header = headers.first { $0.key.lowercased() == "retry-after" }.flatMap { Double($0.value.trimmingCharacters(in: .whitespaces)) }
            return .rateLimited(retryAfter: header ?? retryDelay(in: body))
        }
        if status == 401 || status == 403 || (status == 400 && body.contains("API key not valid")) { return .auth(short) }
        if [500, 502, 503, 504].contains(status) { return .unavailable(short) }
        return .badRequest(short)
    }

    private static func retryDelay(in body: String) -> Double? {
        guard let r = body.range(of: #""retryDelay"\s*:\s*"([0-9.]+)s""#, options: .regularExpression) else { return nil }
        let digits = body[r].drop { !$0.isNumber }.prefix { $0.isNumber || $0 == "." }
        return Double(digits)
    }
}
