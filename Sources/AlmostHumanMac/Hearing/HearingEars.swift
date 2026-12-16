import Foundation
import WhisperKit

/// The hearing test's own copy of her ears: the same Whisper model, loaded only while the test runs, so her real ears
/// (a locked file) are never touched. It can also write words down with hints: names and words she should expect.
public actor HearingEars {
    private var kit: WhisperKit?
    /// The model her ears use (`WhisperTranscriber`'s default).
    static let model = "large-v3-v20240930_turbo_632MB"

    public init() {}

    public func load() async throws {
        guard kit == nil else { return }
        let base = WhisperTranscriber.defaultBase
        guard let folder = WhisperTranscriber.localModel(base: base, model: Self.model) else {
            throw TranscriberError(errorDescription: "My ears aren't downloaded yet. Use me once, then try the test.")
        }
        kit = try await WhisperKit(WhisperKitConfig(model: Self.model, downloadBase: base, modelFolder: folder, tokenizerFolder: base, download: false))
    }

    /// What Whisper writes for this sound: plain, as her ears do now, or with `hints` given to it first.
    public func write(_ samples: [Float], hints: String? = nil) async -> String {
        guard let kit, !samples.isEmpty else { return "" }
        var options = DecodingOptions()
        if let hints, let tokenizer = kit.tokenizer {
            options.promptTokens = tokenizer.encode(text: " " + hints.trimmingCharacters(in: .whitespaces))
            options.usePrefillPrompt = true
        }
        let results = (try? await kit.transcribe(audioArray: samples, decodeOptions: options)) ?? []
        return results.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func unload() { kit = nil }
}
