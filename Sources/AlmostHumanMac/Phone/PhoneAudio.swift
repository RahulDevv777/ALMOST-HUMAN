import AVFoundation
import Foundation

/// The sound files that go to and from the phone engine. Calls use 16 kHz mono.
public struct PhoneAudio: Sendable {
    /// What the caller said: the engine's clip as numbers for speech recognition.
    public var samples: @Sendable (String) -> [Float]
    /// Almost Human's voice (any WAV) as a 16 kHz mono file the engine can play. Returns its path.
    public var playable: @Sendable (Data) throws -> String
    public var discard: @Sendable (String) -> Void

    public init(samples: @escaping @Sendable (String) -> [Float], playable: @escaping @Sendable (Data) throws -> String, discard: @escaping @Sendable (String) -> Void) {
        self.samples = samples; self.playable = playable; self.discard = discard
    }

    static var folder: URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("almost-human-phone-out", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    public static let live = PhoneAudio(
        samples: { path in
            guard let f = try? AVAudioFile(forReading: URL(fileURLWithPath: path)),
                  let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)),
                  (try? f.read(into: b)) != nil, let ch = b.floatChannelData?[0] else { return [] }
            return Array(UnsafeBufferPointer(start: ch, count: Int(b.frameLength)))
        },
        playable: { data in
            let src = folder.appendingPathComponent("in-\(UUID().uuidString).wav")
            let dst = folder.appendingPathComponent("say-\(UUID().uuidString).wav")
            defer { try? FileManager.default.removeItem(at: src) }
            try data.write(to: src)
            let f = try AVAudioFile(forReading: src)
            let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
            guard let conv = AVAudioConverter(from: f.processingFormat, to: target),
                  let inb = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)) else { throw PhoneError.audio }
            try f.read(into: inb)
            let cap = AVAudioFrameCount(Double(f.length) * 16000 / f.processingFormat.sampleRate) + 1024
            guard let outb = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: cap) else { throw PhoneError.audio }
            var gave = false
            var err: NSError?
            conv.convert(to: outb, error: &err) { _, status in
                if gave { status.pointee = .endOfStream; return nil }
                gave = true; status.pointee = .haveData; return inb
            }
            if let err { throw err }
            // A plain 44-byte WAV header, the one form every phone engine reads.
            guard let samples = outb.int16ChannelData?[0] else { throw PhoneError.audio }
            let n = Int(outb.frameLength) * 2
            var h = Data()
            func put32(_ v: Int) { h.append(contentsOf: [UInt8(v & 255), UInt8(v >> 8 & 255), UInt8(v >> 16 & 255), UInt8(v >> 24 & 255)]) }
            func put16(_ v: Int) { h.append(contentsOf: [UInt8(v & 255), UInt8(v >> 8 & 255)]) }
            h.append(contentsOf: Array("RIFF".utf8)); put32(36 + n); h.append(contentsOf: Array("WAVEfmt ".utf8)); put32(16)
            put16(1); put16(1); put32(16000); put32(32000); put16(2); put16(16)
            h.append(contentsOf: Array("data".utf8)); put32(n)
            try (h + Data(bytes: samples, count: n)).write(to: dst)
            return dst.path
        },
        discard: { try? FileManager.default.removeItem(atPath: $0) })
}

public enum PhoneError: Error { case audio }
