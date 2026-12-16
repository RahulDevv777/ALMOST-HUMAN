import Foundation

/// "provider:model", e.g. "gemini:gemini-flash-latest" or "ollama:qwen3:4b" (model ids may contain colons).
public struct ModelRef: Hashable, Codable, Sendable, CustomStringConvertible {
    public let provider: String
    public let model: String

    public init?(_ spec: String) {
        let s = spec.trimmingCharacters(in: .whitespaces)
        guard let i = s.firstIndex(of: ":"), i != s.startIndex, s.index(after: i) != s.endIndex else { return nil }
        provider = String(s[..<i]); model = String(s[s.index(after: i)...])
    }

    public var description: String { "\(provider):\(model)" }

    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let r = ModelRef(s) else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not provider:model")) }
        self = r
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }
}

/// `background`: watches, scheduled jobs and helpers, nobody waiting. They go to a brain on another service first, so
/// they never use up the allowance the owner's own requests need (owner's idea, 2026-12-16: a third brain).
public enum Slot: String, Codable, Sendable { case main, small, background }

/// Which models Almost Human thinks with. `main` is the cloud brain; `fallbacks` take over when it is busy;
/// `small` does tiny side jobs; `local` becomes the main brain only while `localMode` is on.
public struct RoutingConfig: Codable, Sendable, Equatable {
    public var main: ModelRef?
    public var fallbacks: [ModelRef]
    public var small: ModelRef?
    public var local: ModelRef?
    public var localMode: Bool

    public init(main: ModelRef? = nil, fallbacks: [ModelRef] = [], small: ModelRef? = nil, local: ModelRef? = nil, localMode: Bool = false) {
        self.main = main; self.fallbacks = fallbacks; self.small = small; self.local = local; self.localMode = localMode
    }

    /// What's wrong with this setup, in words for the owner. Empty when it's fine.
    public func problems(probes: [ModelRef: ProbeResult]) -> [String] {
        guard let main else { return ["No main model is set. Pick one in Settings, under Brain."] }
        if let p = probes[main], !p.toolCalls {
            return ["\(main) failed the tool-calling check, so it can't be Almost Human's main brain."]
        }
        return []
    }
}
