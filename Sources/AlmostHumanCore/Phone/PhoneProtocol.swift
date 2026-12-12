import Foundation

/// What the phone helper (a separate program that holds the call engine) tells Almost Human, one JSON object per line.
public enum PhoneEvent: Sendable, Equatable {
    case ready
    case registered
    /// "ringing", "connected" or "ended" (with the reason it ended).
    case state(String, why: String)
    case incoming(from: String)
    /// A sentence she played into the call has finished.
    case spoke(wav: String)
    /// What the caller said, as a 16 kHz mono WAV; nil when nobody spoke.
    case heard(wav: String?, ms: Int)
    /// The caller spoke over her: she stopped and the helper is already listening to them.
    case cutin
    case error(String)

    public static func parse(_ line: String) -> PhoneEvent? {
        guard line.hasPrefix("{"), let d = line.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let ev = o["ev"] as? String else { return nil }
        switch ev {
        case "ready": return .ready
        case "registered": return .registered
        case "state": return .state(o["call"] as? String ?? "", why: o["why"] as? String ?? "")
        case "incoming": return .incoming(from: o["from"] as? String ?? "")
        case "spoke": return .spoke(wav: o["wav"] as? String ?? "")
        case "heard": return .heard(wav: o["wav"] as? String, ms: (o["ms"] as? NSNumber)?.intValue ?? 0)
        case "cutin": return .cutin
        case "error": return .error(o["msg"] as? String ?? "")
        default: return nil   // level readings and anything newer than this Almost Human
        }
    }
}

/// What Almost Human asks of the helper.
public enum PhoneCommand: Sendable, Equatable {
    case start(user: String, domain: String)
    case call(to: String)
    case answer
    case hangup
    case say(wav: String)
    /// Like `say`, but the caller may talk over it; the helper then keeps listening with this silence length.
    case sayCuttable(wav: String, endSilenceMs: Int)
    case listen(maxWaitMs: Int, endSilenceMs: Int)
    case quit

    /// One line of JSON, no trailing newline.
    public var line: String {
        var o: [String: Any]
        switch self {
        case .start(let user, let domain): o = ["cmd": "start", "user": user, "domain": domain]
        case .call(let to): o = ["cmd": "call", "to": to]
        case .answer: o = ["cmd": "answer"]
        case .hangup: o = ["cmd": "hangup"]
        case .say(let wav): o = ["cmd": "say", "wav": wav]
        case .sayCuttable(let wav, let s): o = ["cmd": "say", "wav": wav, "cutIn": s]
        case .listen(let w, let s): o = ["cmd": "listen", "maxWaitMs": w, "endSilenceMs": s]
        case .quit: o = ["cmd": "quit"]
        }
        let d = (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? Data()
        return String(decoding: d, as: UTF8.self)
    }
}

/// The phone settings saved with the rest of Almost Human's settings. Off until the owner turns it on.
public struct PhoneSettings: Codable, Sendable, Equatable {
    public var enabled = false
    /// Almost Human's own line name, e.g. "almost-human-mac" (the password lives in the Keychain, never here).
    public var lineName = ""
    /// The owner's line name, the only one she will call or answer.
    public var ownerLine = ""
    public var domain = "sip.linphone.org"
    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        lineName = try c.decodeIfPresent(String.self, forKey: .lineName) ?? ""
        ownerLine = try c.decodeIfPresent(String.self, forKey: .ownerLine) ?? ""
        domain = try c.decodeIfPresent(String.self, forKey: .domain) ?? "sip.linphone.org"
    }

    /// Ready to place a call: switched on, both names filled in.
    public var isReady: Bool { enabled && !lineName.isEmpty && !ownerLine.isEmpty }

    /// A line address in any usual form ("sip:me@host", "sips:me@host;x=y", "\"Me\" <sip:me@host:5060>", "me") as lower-case user and host.
    static func parts(_ address: String) -> (user: String, host: String)? {
        var t = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if let l = t.firstIndex(of: "<"), let r = t.firstIndex(of: ">"), l < r { t = String(t[t.index(after: l)..<r]) }
        for p in ["sips:", "sip:"] where t.lowercased().hasPrefix(p) { t = String(t.dropFirst(p.count)); break }
        if let semi = t.firstIndex(of: ";") { t = String(t[..<semi]) }
        let bits = t.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard let user = bits.first, !user.isEmpty else { return nil }
        let host = bits.count > 1 ? (bits[1].split(separator: ":").first.map(String.init) ?? "") : ""
        return (user.lowercased(), host.lowercased())
    }

    /// Only the owner's own line may call her.
    public func isOwner(_ from: String) -> Bool {
        guard let f = Self.parts(from), let o = Self.parts(ownerLine) else { return false }
        let mine = domain.lowercased()
        return f.user == o.user && (f.host.isEmpty || f.host == mine) && (o.host.isEmpty || o.host == f.host)
    }
}
