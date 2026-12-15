import Foundation

public enum ProviderKind: String, Codable, Sendable { case gemini, openAICompatible }

public struct ProviderConfig: Codable, Sendable, Equatable {
    public var id: String
    public var kind: ProviderKind
    public var baseURL: URL?
    public var label: String

    public init(id: String, kind: ProviderKind, baseURL: URL? = nil, label: String) {
        self.id = id; self.kind = kind; self.baseURL = baseURL; self.label = label
    }
}

/// How the assistant sounds and wakes up. One voice record: engine voice, speed, and the wake word switch.
public struct VoiceSettings: Codable, Sendable, Equatable {
    public var voice = "af_heart"
    public var speed = 1.0
    public var wakeWord = true
    /// The owner can cut in by talking while she speaks.
    public var interrupt = true
    /// Where she shows herself: the notch with the orb for big things, or the orb alone.
    public var presence = PresenceMode.notchAndOrb
    /// Show what the owner said and what she says back, on screen. Off: voice only.
    public var showWords = true
    /// A soft sound and a trackpad tap when she wakes and sleeps.
    public var sounds = true
    /// Answer only the owner's voice, once they've taught her it (Settings → Voice).
    public var onlyMyVoice = true
    /// A dot that glides to each button she presses, so the owner can watch her work. Off: she works quickly, unseen.
    public var showHand = true
    public init() {}


    /// A saved file from before a setting existed keeps everything else.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = VoiceSettings()
        voice = try c.decodeIfPresent(String.self, forKey: .voice) ?? d.voice
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? d.speed
        wakeWord = try c.decodeIfPresent(Bool.self, forKey: .wakeWord) ?? d.wakeWord
        interrupt = try c.decodeIfPresent(Bool.self, forKey: .interrupt) ?? d.interrupt
        presence = (try? c.decodeIfPresent(PresenceMode.self, forKey: .presence)) ?? d.presence
        showWords = try c.decodeIfPresent(Bool.self, forKey: .showWords) ?? d.showWords
        sounds = (try? c.decodeIfPresent(Bool.self, forKey: .sounds)) ?? d.sounds
        onlyMyVoice = (try? c.decodeIfPresent(Bool.self, forKey: .onlyMyVoice)) ?? d.onlyMyVoice
        showHand = (try? c.decodeIfPresent(Bool.self, forKey: .showHand)) ?? d.showHand
    }
}

/// Everything the owner can set, saved as JSON. Keys are never stored here (see `KeyStore`).
public struct AssistantConfig: Codable, Sendable, Equatable {
    public var providers: [ProviderConfig]
    public var routing: RoutingConfig
    public var persona: PersonaSettings
    public var safety: SafetySettings
    public var voice = VoiceSettings()
    public var phone = PhoneSettings()
    /// Ids of the outside services the owner connected. Their keys are in the Keychain.
    public var connections: [String] = []
    public var customConnections: [CustomConnection] = []
    /// How simply she explains and teaches.
    public var tutor = TutorLevel.caveman
    /// Model check results, keyed by "provider:model".
    public var probes: [String: ProbeResult]

    public init(providers: [ProviderConfig], routing: RoutingConfig, persona: PersonaSettings, safety: SafetySettings, probes: [String: ProbeResult] = [:]) {
        self.providers = providers; self.routing = routing; self.persona = persona; self.safety = safety; self.probes = probes
    }

    public static let defaults = AssistantConfig(
        providers: [
            ProviderConfig(id: "gemini", kind: .gemini, label: "Google AI Studio"),
            ProviderConfig(id: "nvidia", kind: .openAICompatible, baseURL: URL(string: "https://integrate.api.nvidia.com/v1"), label: "NVIDIA"),
            ProviderConfig(id: "ollama", kind: .openAICompatible, baseURL: URL(string: "http://127.0.0.1:11434/v1"), label: "Local (Ollama)"),
        ],
        routing: RoutingConfig(),
        persona: PersonaSettings(),
        safety: SafetySettings())

    /// Missing fields (an older file) take their defaults.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AssistantConfig.defaults
        providers = try c.decodeIfPresent([ProviderConfig].self, forKey: .providers) ?? d.providers
        routing = try c.decodeIfPresent(RoutingConfig.self, forKey: .routing) ?? d.routing
        persona = try c.decodeIfPresent(PersonaSettings.self, forKey: .persona) ?? d.persona
        safety = try c.decodeIfPresent(SafetySettings.self, forKey: .safety) ?? d.safety
        voice = try c.decodeIfPresent(VoiceSettings.self, forKey: .voice) ?? d.voice
        phone = try c.decodeIfPresent(PhoneSettings.self, forKey: .phone) ?? PhoneSettings()
        probes = try c.decodeIfPresent([String: ProbeResult].self, forKey: .probes) ?? [:]
        connections = try c.decodeIfPresent([String].self, forKey: .connections) ?? []
        customConnections = try c.decodeIfPresent([CustomConnection].self, forKey: .customConnections) ?? []
        tutor = (try? c.decodeIfPresent(TutorLevel.self, forKey: .tutor)) ?? .caveman
    }

    /// The saved config, or the defaults when there is no file yet.
    public static func load(from url: URL) throws -> AssistantConfig {
        guard FileManager.default.fileExists(atPath: url.path) else { return .defaults }
        return try JSONDecoder().decode(AssistantConfig.self, from: Data(contentsOf: url))
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(self).write(to: url, options: .atomic)
    }

    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Almost Human/config.json")
    }

    public func provider(_ id: String) -> ProviderConfig? { providers.first { $0.id == id } }
}

/// Where API keys come from. The app uses the Keychain; the command line uses the environment.
public protocol KeyStore: Sendable {
    func key(for providerID: String) -> String?
}

/// Reads `ALMOSTHUMAN_<PROVIDER>_KEY`, e.g. `ALMOSTHUMAN_GEMINI_KEY`.
public struct EnvironmentKeyStore: KeyStore {
    private let environment: [String: String]
    public init(environment: [String: String] = ProcessInfo.processInfo.environment) { self.environment = environment }
    public func key(for providerID: String) -> String? {
        let v = environment["ALMOSTHUMAN_\(providerID.uppercased())_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return v?.isEmpty == false ? v : nil
    }
}

public enum Clients {
    /// A client for this model, or nil when its provider is unknown or needs a key that isn't set.
    public static func make(_ ref: ModelRef, config: AssistantConfig, keys: KeyStore, transport: HTTPTransport) -> ModelClient? {
        guard let p = config.provider(ref.provider) else { return nil }
        let key = keys.key(for: p.id)
        switch p.kind {
        case .gemini:
            guard let key else { return nil }
            return p.baseURL.map { GeminiClient(apiKey: key, transport: transport, baseURL: $0) } ?? GeminiClient(apiKey: key, transport: transport)
        case .openAICompatible:
            guard let base = p.baseURL else { return nil }
            if key == nil && !isLocal(base) { return nil }
            return OpenAICompatibleClient(providerID: p.id, baseURL: base, apiKey: key, transport: transport)
        }
    }

    public static func isLocal(_ url: URL) -> Bool { ["127.0.0.1", "localhost", "::1"].contains(url.host ?? "") }
}
