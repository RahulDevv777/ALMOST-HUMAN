import FluidAudio
import Foundation

/// Turns a stretch of 16 kHz mono speech into 256 numbers that describe the voice (the same model family that
/// tells speakers apart in meetings). Runs on the Mac; the models download once, like her other voices.
public actor VoiceID {
    private var manager: DiarizerManager?
    private var loading: Task<Void, Error>?

    public init() {}

    public func prepare() async throws {
        if manager != nil { return }
        let task = loading ?? Task { try await self.load() }
        loading = task
        do { try await task.value } catch { loading = nil; throw error }
    }

    private func load() async throws {
        let models = try await DiarizerModels.downloadIfNeeded()
        let m = DiarizerManager()
        m.initialize(models: models)
        manager = m
    }

    public func embedding(_ samples: [Float]) async throws -> [Float] {
        try await prepare()
        guard let manager else { throw DiarizerError.notInitialized }
        return try manager.extractSpeakerEmbedding(from: samples)
    }
}
