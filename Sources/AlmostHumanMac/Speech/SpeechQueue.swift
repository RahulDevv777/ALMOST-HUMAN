import Foundation
import AlmostHumanCore

/// Makes speech audio (WAV) from text.
public protocol Synthesizer: Sendable {
    func prepare() async throws
    func audio(for text: String) async throws -> Data
}

/// Plays a WAV clip and returns when it has finished (or was stopped).
public protocol AudioOut: Sendable {
    func play(_ wav: Data) async throws
    func stop() async
    /// Holds the clip where it is (and any clip that follows) until `resume`.
    func pause() async
    func resume() async
}

extension AudioOut {
    public func pause() async {}
    public func resume() async {}
}

/// The clip playing now: its words, when it started, and how long it lasts.
public struct SpokenClip: Sendable, Equatable {
    public let text: String
    public let start: Date
    public let seconds: Double

    /// How long a WAV clip plays, from its header; a guess from the words if the header can't be read.
    static func seconds(_ wav: Data, _ text: String) -> Double {
        let b = [UInt8](wav.prefix(44))
        if b.count == 44, b[0] == 0x52, b[8] == 0x57 {
            func u32(_ i: Int) -> Double { Double(UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24) }
            let channels = Double(UInt16(b[22]) | UInt16(b[23]) << 8), bits = Double(UInt16(b[34]) | UInt16(b[35]) << 8), rate = u32(24)
            let perSecond = rate * channels * bits / 8
            if perSecond > 0 { return Double(wav.count - 44) / perSecond }
        }
        return Double(text.count) / 14
    }
}

/// Speaks sentences in order as they arrive. The next sentence is made while the current one plays,
/// and `stop()` silences Almost Human at once.
public actor SpeechQueue {
    private let synth: Synthesizer
    private let out: AudioOut
    private var pending: [String] = []
    private var worker: Task<Void, Never>?
    private var generation = 0
    public private(set) var isSpeaking = false
    /// The words she is saying now, or said last.
    public private(set) var saying = ""
    /// Characters still to be said, the clip playing now included.
    public private(set) var unsaid = 0
    /// The clip playing now, for showing her words in step with her voice.
    public private(set) var clip: SpokenClip?
    /// When she was first heard since she was last quiet.
    public private(set) var heardSince: Date?

    public func pause() async { await out.pause() }
    public func resume() async { await out.resume() }

    public init(synth: Synthesizer, out: AudioOut) { self.synth = synth; self.out = out }

    public func say(_ sentence: String) {
        let text = SpeechText.clean(sentence)
        guard !text.isEmpty else { return }
        pending.append(text)
        unsaid += text.count
        if worker == nil {
            isSpeaking = true
            let g = generation
            worker = Task { await self.drain(g) }
        }
    }

    /// Waits until everything queued so far has been spoken.
    public func finish() async {
        while let w = worker { await w.value }
    }

    public func stop() async {
        generation += 1
        pending.removeAll()
        unsaid = 0
        worker?.cancel()
        worker = nil
        isSpeaking = false
        clip = nil
        heardSince = nil
        await out.stop()
    }

    /// The waiting sentences, joined into one clip of up to ~300 characters: fewer joins sound smoother.
    private func takeChunk() -> String {
        var chunk = pending.removeFirst()
        while let next = pending.first, chunk.count + next.count < 300 { chunk += " " + pending.removeFirst() }
        return chunk
    }

    private func drain(_ g: Int) async {
        var next: Task<Data?, Never>?
        var nextText = ""
        while g == generation, !Task.isCancelled {
            let audio: Data?
            let text: String
            if let n = next {
                text = nextText
                audio = await n.value; next = nil
            } else if !pending.isEmpty {
                let s = takeChunk()
                text = s
                do { audio = try await synth.audio(for: s) } catch { NSLog("[almost-human] voice failed for %d chars: %@", s.count, "\(error)"); audio = nil }
            } else {
                break
            }
            if g == generation, !pending.isEmpty {
                let s = takeChunk(), synth = self.synth
                nextText = s
                next = Task {
                    do { return try await synth.audio(for: s) } catch { NSLog("[almost-human] voice failed for %d chars: %@", s.count, "\(error)"); return nil }
                }
            }
            if let audio, g == generation, !Task.isCancelled {
                saying = text
                if heardSince == nil { heardSince = Date() }
                clip = SpokenClip(text: text, start: Date(), seconds: SpokenClip.seconds(audio, text))
                try? await out.play(audio)
            }
            if g == generation { unsaid = max(0, unsaid - text.count) }
            if next == nil, pending.isEmpty { break }
        }
        next?.cancel()
        if g == generation { worker = nil; isSpeaking = false; unsaid = 0; clip = nil; heardSince = nil }
    }
}
