import AVFoundation

/// The mic that listens while Almost Human is talking, so the owner can cut in. Never used for ordinary listening.
public protocol InterruptEar: AnyObject, Sendable {
    func start(_ onChunk: @escaping @Sendable ([Float]) -> Void) async throws
    func stop() async
}

/// The Mac's mic with Apple's echo cancelling, so her own voice is taken out of what it hears. Automatic gain is
/// off: with it on, room noise is turned up until it looks like speech (measured, design 2026-12-04).
public final class EchoCancelledMic: InterruptEar, @unchecked Sendable {
    /// Opening and closing take up to a second, so they happen off the main thread, one at a time.
    private let queue = DispatchQueue(label: "ai.almosthuman.interrupt-mic")
    private var engine: AVAudioEngine?
    private var watcher: NSObjectProtocol?

    public init() {}

    public func start(_ onChunk: @escaping @Sendable ([Float]) -> Void) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            queue.async { c.resume(with: Result { try self.open(onChunk) }) }
        }
    }

    public func stop() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            queue.async { self.close(); c.resume() }
        }
    }

    private func open(_ onChunk: @escaping @Sendable ([Float]) -> Void) throws {
        close()
        let engine = AVAudioEngine(), input = engine.inputNode
        try input.setVoiceProcessingEnabled(true)
        input.isVoiceProcessingAGCEnabled = false
        // Music and videos keep their volume.
        input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0,
              let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate, channels: 1, interleaved: false),
              let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: mono, to: target) else {
            throw MicError(errorDescription: "I can't open the microphone while talking.")
        }
        // Without this the engine fails to start with voice processing on.
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 2))
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            // Every channel carries the same cleaned sound; take the first.
            guard let from = buffer.floatChannelData, let one = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength),
                  let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * 16_000 / mono.sampleRate) + 32) else { return }
            one.frameLength = buffer.frameLength
            one.floatChannelData![0].update(from: from[0], count: Int(buffer.frameLength))
            nonisolated(unsafe) var fed = false
            var error: NSError?
            converter.convert(to: out, error: &error) { _, status in
                if fed { status.pointee = .noDataNow; return nil }
                fed = true; status.pointee = .haveData; return one
            }
            guard error == nil, let data = out.floatChannelData else { return }
            onChunk(Array(UnsafeBufferPointer(start: data[0], count: Int(out.frameLength))))
        }
        engine.prepare()
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            try? input.setVoiceProcessingEnabled(false)
            throw MicError(errorDescription: "I can't start the microphone while talking: \(error.localizedDescription)")
        }
        self.engine = engine
        // It opens before she talks, and her voice starting can make the Mac reconfigure the sound and stop this
        // engine without an error: she then heard nothing for the whole answer (2026-12-15). Start it again.
        watcher = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            self?.queue.async {
                guard let engine = self?.engine, !engine.isRunning else { return }
                do { try engine.start() } catch { NSLog("[almost-human] interrupt mic didn't restart: %@", "\(error)") }
            }
        }
    }

    private func close() {
        guard let engine else { return }
        if let watcher { NotificationCenter.default.removeObserver(watcher); self.watcher = nil }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        try? engine.inputNode.setVoiceProcessingEnabled(false)
        self.engine = nil
    }
}
