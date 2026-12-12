import Foundation

/// A service the owner added themselves by typing its name and address (any MCP service).
public struct CustomConnection: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let url: URL

    public var service: ConnectionService {
        ConnectionService(id: id, name: name, url: url, spoken: [name.lowercased()], standing: .ready)
    }

    /// Checks what the owner typed. Returns the new connection, or what to tell them.
    public static func make(name: String, address: String, existing: [CustomConnection]) -> Result<CustomConnection, CustomError> {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.count >= 3, name.count <= 40, name.contains(where: \.isLetter) else { return .failure(.init("Give it a name of 3 to 40 letters, the one you will say aloud.")) }
        let lower = name.lowercased()
        let taken = ConnectionService.all.contains { $0.name.lowercased() == lower || $0.spoken.contains(lower) } || existing.contains { $0.name.lowercased() == lower }
        if taken { return .failure(.init("There is already a connection called \(name). Pick another name.")) }
        guard let url = safeURL(address) else {
            return .failure(.init("That address doesn't look right. It should start with https:// and be the service's MCP address."))
        }
        let slug = String(lower.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }).split(separator: "-").joined(separator: "-")
        var id = "custom-" + (slug.isEmpty ? "service" : String(slug.prefix(24))), n = 1
        let base = id
        while existing.contains(where: { $0.id == id }) { n += 1; id = "\(base)-\(n)" }
        return .success(CustomConnection(id: id, name: name, url: url))
    }

    /// https anywhere; plain http only for a service on the owner's own network. No sign-in details inside the address.
    static func safeURL(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), let host = url.host?.lowercased(), !host.isEmpty,
              url.user == nil, url.password == nil, url.fragment == nil else { return nil }
        switch url.scheme?.lowercased() {
        case "https": return url
        case "http": return isOwnNetwork(host) ? url : nil
        default: return nil
        }
    }

    private static func isOwnNetwork(_ host: String) -> Bool {
        if host == "localhost" || host.hasSuffix(".local") { return true }
        let p = host.split(separator: ".").compactMap { Int($0) }
        guard p.count == 4, p.allSatisfy({ (0...255).contains($0) }) else { return false }
        return p[0] == 10 || p[0] == 127 || (p[0] == 192 && p[1] == 168) || (p[0] == 172 && (16...31).contains(p[1]))
    }
}

public struct CustomError: Error, Sendable, Equatable {
    public let message: String
    init(_ m: String) { message = m }
}
