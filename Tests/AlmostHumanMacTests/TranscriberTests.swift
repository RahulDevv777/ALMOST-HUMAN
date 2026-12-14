import Foundation
import Testing
@testable import AlmostHumanMac

// BUGS #30: Whisper was read from ~/Documents, whose permission resets on every reinstall, and checked
// online at each launch; when either failed she had no ears. It now loads offline from Almost Human's own folder.
@Test func whisperLoadsFromAssistantsOwnFolderWhenPresent() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("almost-human-hf-\(UUID())")
    defer { try? FileManager.default.removeItem(at: base) }
    #expect(WhisperTranscriber.localModel(base: base, model: "m1") == nil)
    let folder = base.appendingPathComponent("models/argmaxinc/whisperkit-coreml/openai_whisper-m1")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    // 2026-12-15: a download cut off half way was loaded anyway, and the app crashed on every start.
    let parts = ["MelSpectrogram", "AudioEncoder", "TextDecoder"].flatMap { m in ["model.mil", "coremldata.bin", "weights/weight.bin"].map { "\(m).mlmodelc/\($0)" } }
    for part in parts {
        #expect(WhisperTranscriber.localModel(base: base, model: "m1") == nil)
        let file = folder.appendingPathComponent(part)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1]).write(to: file)
    }
    #expect(WhisperTranscriber.localModel(base: base, model: "m1") == folder.path)
    let partial = base.appendingPathComponent("models/argmaxinc/whisperkit-coreml/.cache/huggingface/download/openai_whisper-m1/TextDecoderContextPrefill.mlmodelc")
    try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: true)
    try Data([1]).write(to: partial.appendingPathComponent("weight.bin.abc.incomplete"))
    #expect(WhisperTranscriber.localModel(base: base, model: "m1") == nil)
    #expect(!WhisperTranscriber.defaultBase.path.contains("/Documents/"))
    #expect(WhisperTranscriber.defaultBase.path.contains("Application Support/Almost Human"))
}
