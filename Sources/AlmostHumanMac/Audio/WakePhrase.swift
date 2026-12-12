import AlmostHumanCore
import AVFoundation
import Speech

/// Whether some heard words contain the wake phrase: a greeting followed by the assistant's name, whatever the owner
/// named it (one word or several).
public enum WakePhrase {
    private static let greetings: Set<String> = ["hey", "hi", "ok", "okay"]

    public static func matches(_ heard: String, name: String = Called.fallback) -> Bool {
        let wanted = Called.words(name)
        guard !wanted.isEmpty else { return false }
        let words = Called.words(heard)
        guard words.count > wanted.count else { return false }
        for i in 0..<(words.count - wanted.count) where greetings.contains(words[i]) {
            if Array(words[(i + 1)...(i + wanted.count)]) == wanted { return true }
        }
        return false
    }
}

public protocol WakeListener: AnyObject {
    func start(onWake: @escaping @MainActor () -> Void) throws
    func stop()
}

/// Listens for "Hey <name>" with Apple's on-device recognition. Recognition only: the assistant never speaks
/// with Apple's voice. Nothing leaves the Mac.
public final class AppleWakeWord: WakeListener, @unchecked Sendable {
    private let name: String
    private var engine = AVAudioEngine()
    private let recognizer: SFSpeechRecognizer?
    private let lock = NSLock()
    private var _request: SFSpeechAudioBufferRecognitionRequest?
    private var request: SFSpeechAudioBufferRecognitionRequest? {
        get { lock.withLock { _request } }
        set { lock.withLock { _request = newValue } }
    }
    private var task: SFSpeechRecognitionTask?
    private var restartTimer: Timer?
    private var onWake: (@MainActor () -> Void)?
    private var running = false

    public init(name: String = Called.fallback, locale: Locale = .current) {
        self.name = name
        recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    }

    public static func requestPermission() async -> Bool {
        await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) } }
    }

    public func start(onWake: @escaping @MainActor () -> Void) throws {
        guard !running else { return }
        guard let recognizer, recognizer.supportsOnDeviceRecognition else {
            throw MicError(errorDescription: "\"Hey \(name)\" needs on-device speech recognition, which isn't available for this language on this Mac.")
        }
        self.onWake = onWake
        engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw MicError(errorDescription: "There's no microphone, so \"Hey \(name)\" can't listen.")
        }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            self?.request?.append(buffer)
        }
        engine.prepare()
        try engine.start()
        running = true
        beginRequest()
        // Recognition requests are meant to be short: start a fresh one regularly.
        restartTimer = Timer.scheduledTimer(withTimeInterval: 50, repeats: true) { [weak self] _ in self?.beginRequest() }
    }

    public func stop() {
        guard running else { return }
        restartTimer?.invalidate(); restartTimer = nil
        task?.cancel(); task = nil
        request?.endAudio(); request = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        running = false
    }

    private func beginRequest() {
        task?.cancel()
        request?.endAudio()
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.requiresOnDeviceRecognition = true
        r.shouldReportPartialResults = true
        request = r
        task = recognizer?.recognitionTask(with: r) { [weak self] result, _ in
            guard let self, let text = result?.bestTranscription.formattedString, WakePhrase.matches(text, name: self.name) else { return }
            let wake = self.onWake
            DispatchQueue.main.async {
                guard self.running else { return }
                self.beginRequest()
                if let wake { MainActor.assumeIsolated { wake() } }
            }
        }
    }
}
