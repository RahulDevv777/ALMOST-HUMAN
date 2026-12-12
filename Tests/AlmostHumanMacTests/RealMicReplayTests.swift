import Foundation
import Testing
@testable import AlmostHumanMac

/// Replays real mic recordings (16 kHz mono Float32 files) through the old and the new listener and prints when each
/// would start and end. Runs only when ALMOSTHUMAN_MIC_DIR names a folder of recordings; otherwise it does nothing.
@Test func replayRealMicRecordings() throws {
    guard let dir = ProcessInfo.processInfo.environment["ALMOSTHUMAN_MIC_DIR"] else { return }
    let files = try FileManager.default.contentsOfDirectory(atPath: dir).filter { $0.hasSuffix(".raw") }.sorted()
    for f in files {
        let d = try Data(contentsOf: URL(fileURLWithPath: dir + "/" + f))
        let s: [Float] = d.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        var lines: [String] = []
        for (name, make) in [("old", { SilenceDetector(endSilence: 1.1, maxNoSpeech: 8) }), ("new", { TurnCoordinator.defaultDetector(idleTimeout: 8) })] {
            var det = make(), out: [String] = [], i = 0
            while i < s.count {
                let c = Array(s[i..<min(i + 1365, s.count)]); i += c.count
                if let e = det.feed(c) { out.append("\(e)@\(String(format: "%.2f", Double(i) / 16_000))") }
            }
            lines.append("\(name): " + (out.isEmpty ? "(still listening at \(String(format: "%.1f", Double(s.count) / 16_000)) s)" : out.joined(separator: " ")))
        }
        let levels = stride(from: 0, to: s.count - 1365, by: 1365).map { SilenceDetector.rms(Array(s[$0..<$0 + 1365])) }.sorted()
        print("MIC \(f) room-min \(String(format: "%.4f", levels.first ?? 0)) median \(String(format: "%.4f", levels[levels.count / 2])) max \(String(format: "%.4f", levels.last ?? 0)) | " + lines.joined(separator: " | "))
    }
}
