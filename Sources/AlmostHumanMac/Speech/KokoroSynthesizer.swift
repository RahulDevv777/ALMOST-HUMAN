import Foundation
import FluidAudio

/// Kokoro-82M on the Neural Engine (FluidAudio). The model downloads once, on first use.
public actor KokoroSynthesizer: Synthesizer {
    /// A loaded voice: text in, WAV out.
    typealias Speak = @Sendable (String) async throws -> Data
    private let load: @Sendable () async throws -> Speak
    /// The one load, under way or done. Whoever asks while it runs waits for it (never a second download).
    private var loading: Task<Speak, Error>?

    public init(voice: String = "af_heart", speed: Float = 1.0) {
        load = {
            let m = KokoroAneManager(defaultVoice: voice)
            try await m.initialize()
            return { try await m.synthesize(text: $0, voice: voice, speed: speed) }
        }
    }

    init(load: @escaping @Sendable () async throws -> Speak) { self.load = load }

    public func prepare() async throws { _ = try await loaded() }

    public func audio(for text: String) async throws -> Data { try await loaded()(text) }

    private func loaded() async throws -> Speak {
        let task = loading ?? Task { [load] in try await load() }
        loading = task
        do { return try await task.value } catch {
            // Failed: the next to ask starts afresh.
            if loading == task { loading = nil }
            throw error
        }
    }

    /// Kokoro's English voices, for the voice picker.
    public static let voices = ["af_heart", "af_bella", "af_nicole", "af_sarah", "af_sky", "am_adam", "am_michael",
                                "bf_emma", "bf_isabella", "bm_george", "bm_lewis"]
}
