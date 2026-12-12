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

    /// The downloaded model's folder under `base`, if it's there.
    static func localModel(base: URL, model: String) -> String? {
        let folder = base.appendingPathComponent("models/argmaxinc/whisperkit-coreml/openai_whisper-\(model)")
        return FileManager.default.fileExists(atPath: folder.path) ? folder.path : nil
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
        let text = (results.first ?? nil)?.map(\.text).joined(separator: " ") ?? ""
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// WhisperKit isn't marked Sendable; it's only ever used inside the transcriber actor.
final class KitBox: @unchecked Sendable {
    let kit: WhisperKit
    init(_ kit: WhisperKit) { self.kit = kit }
}
