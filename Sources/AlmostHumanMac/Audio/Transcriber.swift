import Foundation
import WhisperKit

/// Turns 16 kHz mono audio into text.
public protocol Transcriber: Sendable {
    func prepare() async throws
    func transcribe(_ samples: [Float]) async throws -> String
}

public struct TranscriberError: LocalizedError {
    public let errorDescription: String?
}

/// WhisperKit on the Neural Engine. The model downloads once, on first use.
public actor WhisperTranscriber: Transcriber {
    private let model: String
    private var kit: WhisperKit?
    /// One load at a time: asking to transcribe while it loads waits for that load, not a second one.
    private var loading: Task<KitBox, Error>?

    public init(model: String = "large-v3-v20240930_turbo_632MB") { self.model = model }

    /// Almost Human's own model folder. Not ~/Documents: that needs a permission macOS resets on every reinstall,
    /// and without it she had no ears (BUGS #30).
    public static var defaultBase: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Almost Human/huggingface", isDirectory: true)
    }

    /// The downloaded model's folder under `base`, if all of it is there. A download cut off half way
    /// leaves the folder behind, and loading that crashes CoreML; nil makes it fetch what's missing.
    static func localModel(base: URL, model: String) -> String? {
        let repo = base.appendingPathComponent("models/argmaxinc/whisperkit-coreml")
        let folder = repo.appendingPathComponent("openai_whisper-\(model)")
        let needed = ["MelSpectrogram", "AudioEncoder", "TextDecoder"].flatMap { m in
            ["model.mil", "coremldata.bin", "weights/weight.bin"].map { "\(m).mlmodelc/\($0)" }
        }
        guard needed.allSatisfy({ FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }) else { return nil }
        let partial = repo.appendingPathComponent(".cache/huggingface/download/openai_whisper-\(model)")
        let halves = FileManager.default.enumerator(atPath: partial.path)?.contains { ($0 as? String)?.hasSuffix(".incomplete") == true }
        return halves == true ? nil : folder.path
    }

    public func prepare() async throws {
        guard kit == nil else { return }
        let base = Self.defaultBase, model = self.model
        let task = loading ?? Task {
            if let folder = Self.localModel(base: base, model: model) {
                // Already downloaded: load it offline, no network check at launch.
                return KitBox(try await WhisperKit(WhisperKitConfig(model: model, downloadBase: base, modelFolder: folder, tokenizerFolder: base, download: false)))
            }
            return KitBox(try await WhisperKit(WhisperKitConfig(model: model, downloadBase: base, tokenizerFolder: base)))
        }
        loading = task
        do {
            kit = try await task.value.kit
            loading = nil
        } catch {
            loading = nil
            throw TranscriberError(errorDescription: "I couldn't load my ears (Whisper model \(model)): \(error.localizedDescription)")
        }
    }

    public func transcribe(_ samples: [Float]) async throws -> String {
        try await prepare()
        guard let kit, !samples.isEmpty else { return "" }
        let results = await kit.transcribe(audioArrays: [samples])
        let done = results.first ?? nil
        // Only when every piece is what Whisper itself calls noise; otherwise the text is exactly as before.
        let segments = done?.flatMap(\.segments) ?? []
        if !segments.isEmpty, segments.allSatisfy({ Self.isNoise(noSpeech: $0.noSpeechProb, avgLogprob: $0.avgLogprob, compression: $0.compressionRatio) }) { return "" }
        let text = done?.map(\.text).joined(separator: " ") ?? ""
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whisper's own test for words it wrote for sound that isn't speech (2026-12-15: a quiet room was answered):
    /// probably no speech and unsure of the words, or the same words repeating.
    static func isNoise(noSpeech: Float, avgLogprob: Float, compression: Float) -> Bool {
        (noSpeech > 0.6 && avgLogprob < -1.0) || compression > 2.4
    }
}

/// WhisperKit isn't marked Sendable; it's only ever used inside the transcriber actor.
final class KitBox: @unchecked Sendable {
    let kit: WhisperKit
    init(_ kit: WhisperKit) { self.kit = kit }
}
