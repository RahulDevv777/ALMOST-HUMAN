import Foundation

/// The models a provider offers, for the setup screen and `almost-human-cli models`.
public enum ModelCatalog {
    public static func list(_ p: ProviderConfig, key: String?, transport: HTTPTransport) async throws -> [String] {
        let base = p.baseURL ?? URL(string: "https://generativelanguage.googleapis.com/v1beta")!
        var req = URLRequest(url: base.appendingPathComponent("models"))
        if p.kind == .gemini {
            req = URLRequest(url: URL(string: base.absoluteString + "/models?pageSize=1000")!)
            if let key { req.setValue(key, forHTTPHeaderField: "x-goog-api-key") }
        } else if base.host == "api.anthropic.com", let key {
            req.setValue(key, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        } else if let key {
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        var body = ""
        for try await line in try await transport.lines(req) { body += line + "\n" }
        guard let json = try? JSONValue(parsing: body) else { throw ProviderError.malformed(String(body.prefix(200))) }

        let ids: [String]
        if p.kind == .gemini {
            ids = (json["models"]?.arrayValue ?? []).compactMap { m in
                let methods = m["supportedGenerationMethods"]?.arrayValue ?? []
                guard methods.contains(.string("generateContent")), let name = m["name"]?.stringValue else { return nil }
                return name.hasPrefix("models/") ? String(name.dropFirst(7)) : name
            }
        } else {
            ids = (json["data"]?.arrayValue ?? []).compactMap { $0["id"]?.stringValue }
        }
        return ids.sorted()
    }
}
