import AVFoundation

/// Where Almost Human's ears get audio from: 16 kHz mono Float chunks.
public protocol MicSource: AnyObject, Sendable {
    func start(_ onChunk: @escaping @Sendable ([Float]) -> Void) throws
    func stop()
    /// `cleanup`: Apple's voice processing (background noise and the Mac's own sound taken out). `ready` comes once
    /// the first audio arrives; `failed` if the mic could not open at all.
    func start(_ onChunk: @escaping @Sendable ([Float]) -> Void, cleanup: Bool,
               ready: @escaping @Sendable () -> Void, failed: @escaping @Sendable (String) -> Void) throws
}

public extension MicSource {
    func start(_ onChunk: @escaping @Sendable ([Float]) -> Void, cleanup: Bool,
               ready: @escaping @Sendable () -> Void, failed: @escaping @Sendable (String) -> Void) throws {
        try start(onChunk)
        ready()
    }
}

public struct MicError: LocalizedError {
    public let errorDescription: String?
}

/// The Mac's microphone, converted to 16 kHz mono for Whisper.
/// Opening with voice cleanup takes about 0.9 s (0.3 s plain, measured 2026-12-11), so it happens on its own queue and
/// never holds up the app. After a stop the cleaned mic stays open a moment, so listening again (every 8 s while she
/// waits) reuses it with no deaf gap. If cleanup can't start, the plain mic is used instead.
public final class MicCapture: MicSource, @unchecked Sendable {
    private let queue = DispatchQueue(label: "ai.almosthuman.mic")
    private let lock = NSLock()
    // Guarded by `lock`: who gets the audio now.
    private var sink: (@Sendable ([Float]) -> Void)?
    private var readyOnce: (@Sendable () -> Void)?
    private var generation = 0
    // Used only on `queue`.
    private var engine: AVAudioEngine?
    private var engineCleaned = false
    private var linger: DispatchWorkItem?
    private var resetWatch: NSObjectProtocol?
    /// When macOS last reset the audio under her: several in a row and the plain mic is used instead.
    private var resets: [Date] = []
    /// How long a cleaned mic stays open after a stop, waiting to be reused.
    static let lingerSeconds = 1.0

    public init() {}

    public func start(_ onChunk: @escaping @Sendable ([Float]) -> Void) throws {
        try start(onChunk, cleanup: false, ready: {}, failed: { NSLog("[almost-human] mic: %@", $0) })
    }

    public func start(_ onChunk: @escaping @Sendable ([Float]) -> Void, cleanup: Bool,
                      ready: @escaping @Sendable () -> Void, failed: @escaping @Sendable (String) -> Void) throws {
        let g: Int = lock.withLock { generation += 1; sink = onChunk; readyOnce = ready; return generation }
        queue.async { [self] in
            guard lock.withLock({ generation == g }) else { return }
            linger?.cancel(); linger = nil
            if let e = engine, e.isRunning, engineCleaned == cleanup { return }   // still open: the next chunk goes to the new listener
            close()
            do { try open(cleanup: cleanup) } catch {
                guard cleanup else { failed(error.localizedDescription); return }
                NSLog("[almost-human] mic: voice cleanup didn't start (%@); using the plain mic", error.localizedDescription)
                do { try open(cleanup: false) } catch { failed(error.localizedDescription) }
            }
        }
    }

    public func stop() {
        lock.withLock { generation += 1; sink = nil; readyOnce = nil }
        queue.async { [self] in
            linger?.cancel(); linger = nil
            guard engine != nil else { return }
            guard engineCleaned else { close(); return }
            let item = DispatchWorkItem { [weak self] in self?.close() }
            linger = item
            queue.asyncAfter(deadline: .now() + Self.lingerSeconds, execute: item)
        }
    }

    private func deliver(_ chunk: [Float]) {
        let (to, ready): ((@Sendable ([Float]) -> Void)?, (@Sendable () -> Void)?) = lock.withLock {
            let r = readyOnce; readyOnce = nil; return (sink, r)
        }
        guard let to else { return }
        ready?()
        to(chunk)
    }

    private func open(cleanup: Bool) throws {
        let engine = AVAudioEngine(), input = engine.inputNode
        if cleanup {
            try input.setVoiceProcessingEnabled(true)
            // Automatic gain turns room noise up until it looks like speech (measured 2026-12-04).
            input.isVoiceProcessingAGCEnabled = false
            // Music and videos keep their volume.
            input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        }
        let format = input.outputFormat(forBus: 0)
        let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
        guard format.sampleRate > 0,
              let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: mono, to: target) else {
            if cleanup { try? input.setVoiceProcessingEnabled(false) }
            throw MicError(errorDescription: "I can't open the microphone. Check that Almost Human has Microphone permission.")
        }
        // Voice processing won't start without an output connected.
        if cleanup { engine.connect(engine.mainMixerNode, to: engine.outputNode, format: AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 2)) }
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            // The first channel: with cleanup every channel carries the same cleaned sound; plain mics are mono.
            guard let self, let from = buffer.floatChannelData,
                  let one = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength),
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
            self.deliver(Array(UnsafeBufferPointer(start: data[0], count: Int(out.frameLength))))
        }
        engine.prepare()
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            if cleanup { try? input.setVoiceProcessingEnabled(false) }
            throw MicError(errorDescription: "I can't start the microphone: \(error.localizedDescription)")
        }
        self.engine = engine
        engineCleaned = cleanup
        // macOS sometimes resets the audio just after a cleaned mic starts ("iounit configuration changed"); AVAudioEngine
        // then stops on its own and she would sit "listening" to nothing (owner, 2026-12-11). Open it again.
        resetWatch = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self, weak engine] _ in
            guard let self else { return }
            self.queue.async { self.reopen(after: engine) }
        }
    }

    /// The audio was reset under a running mic: reopen it for whoever is listening; nobody listening, just close.
    private func reopen(after old: AVAudioEngine?) {
        guard let old, old === engine else { return }
        let cleanup = engineCleaned
        close()
        guard lock.withLock({ sink != nil }) else { return }
        let now = Date()
        resets = resets.filter { now.timeIntervalSince($0) < 10 } + [now]
        // Three resets in ten seconds: the cleaned mic isn't settling, so the plain one keeps her hearing.
        let clean = cleanup && resets.count < 3
        NSLog("[almost-human] mic: audio was reset; opening it again (%@)", clean ? "cleaned" : "plain")
        do { try open(cleanup: clean) } catch {
            do { try open(cleanup: false) } catch { NSLog("[almost-human] mic: couldn't reopen: %@", error.localizedDescription) }
        }
    }

    private func close() {
        if let w = resetWatch { NotificationCenter.default.removeObserver(w); resetWatch = nil }
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        if engineCleaned { try? engine.inputNode.setVoiceProcessingEnabled(false) }
        self.engine = nil
    }
}
