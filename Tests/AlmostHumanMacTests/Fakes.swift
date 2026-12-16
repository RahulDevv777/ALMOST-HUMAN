import Foundation
import AlmostHumanCore
@testable import AlmostHumanMac

/// Returns the text itself as the "audio".
struct FakeSynth: Synthesizer {
    func prepare() async throws {}
    func audio(for text: String) async throws -> Data { Data(text.utf8) }
}

/// Records what was played; each clip takes `clip` to play.
final class FakeOut: AudioOut, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    private var busy = false, held = false
    private(set) var paused = 0, resumed = 0
    func pause() async { lock.withLock { held = true; paused += 1 } }
    func resume() async { lock.withLock { if held { resumed += 1 }; held = false } }
    let clip: Duration
    init(clip: Duration = .milliseconds(50)) { self.clip = clip }

    var played: [String] { lock.withLock { log } }
    var isPlaying: Bool { lock.withLock { busy } }

    func play(_ wav: Data) async throws {
        lock.withLock { log.append(String(decoding: wav, as: UTF8.self)); busy = true }
        defer { lock.withLock { busy = false } }
        var left = clip
        while left > .zero {
            try await Task.sleep(for: .milliseconds(5))
            lock.withLock { if !held { left -= .milliseconds(5) } }
        }
    }

    func stop() async { lock.withLock { busy = false; held = false } }
}

/// Each start plays one scripted utterance (speech then quiet) if any are left, else quiet.
/// Records whether it was ever started while audio was playing.
final class FakeMic: MicSource, @unchecked Sendable {
    private let lock = NSLock()
    private var utterances: Int
    private var task: Task<Void, Never>?
    private(set) var starts = 0
    private(set) var startedWhilePlaying = false
    var playing: () -> Bool = { false }
    /// Silent chunks (0.1 s each) before the speech, to test hearing someone after a long quiet spell.
    var leadingQuiet = 0

    init(utterances: Int) { self.utterances = utterances }

    /// A mic that starts but never delivers audio (a headset switching away).
    var dead = false

    func start(_ onChunk: @escaping @Sendable ([Float]) -> Void) throws {
        if dead { lock.withLock { starts += 1 }; return }
        let speak: Bool = lock.withLock {
            starts += 1
            if playing() { startedWhilePlaying = true }
            if utterances > 0 { utterances -= 1; return true }
            return false
        }
        let loud: [Float] = (0..<1600).map { Float(sin(Double($0) * 0.2) * 0.1) }
        let quiet = [Float](repeating: 0, count: 1600)
        task = Task {
            let lead = speak ? Array(repeating: quiet, count: self.leadingQuiet) : []
            let chunks = lead + (speak ? Array(repeating: loud, count: 3) : []) + Array(repeating: quiet, count: 200)
            for c in chunks {
                if Task.isCancelled { return }
                onChunk(c)
                try? await Task.sleep(for: .milliseconds(1))
            }
        }
    }

    func stop() { task?.cancel(); task = nil }
}

struct FailingTranscriber: Transcriber {
    func prepare() async throws {}
    func transcribe(_ samples: [Float]) async throws -> String { try await Task.sleep(for: .milliseconds(50)); throw MicError(errorDescription: "model not ready") }
}

actor FakeTranscriber: Transcriber {
    private var script: [String]
    private(set) var calls = 0
    init(_ script: [String]) { self.script = script }
    func prepare() async throws {}
    func transcribe(_ samples: [Float]) async throws -> String {
        calls += 1
        return script.isEmpty ? "" : script.removeFirst()
    }
}

/// Plays scripted events, waits `delay` (cancellable), then returns `outcome`.
final class FakeBrain: Brain, @unchecked Sendable {
    private let lock = NSLock()
    let events: [TurnEvent]
    let outcome: TurnOutcome
    let delay: Duration
    var gap: Duration = .zero
    private var inputs: [String] = []
    private(set) var cancelled = false

    init(events: [TurnEvent], outcome: TurnOutcome? = nil, delay: Duration = .zero) {
        self.events = events
        self.delay = delay
        let text = events.compactMap { if case .text(let t) = $0 { return t }; return nil }.joined()
        self.outcome = outcome ?? TurnOutcome(messages: [], finalText: text, status: .completed)
    }

    var asked: [String] { lock.withLock { inputs } }
    private var cuts: [String] = []
    var cutOff: [String] { lock.withLock { cuts } }
    func cutIn(during saying: String) { lock.withLock { cuts.append(saying) } }

    /// Steering: off unless a test turns it on, like a brain that can't take words mid-task.
    var takesSteers = false
    private var steers: [String] = []
    var steered: [String] { lock.withLock { steers } }
    /// Steering words it never got to use, handed back once.
    var leftover: [String] = []
    func steer(_ words: String) -> Bool { lock.withLock { guard takesSteers else { return false }; steers.append(words); return true } }
    func unusedSteers() -> [String] { lock.withLock { defer { leftover = [] }; return leftover } }

    func reply(to text: String, image: ImageData?, onEvent: @escaping @Sendable (TurnEvent) -> Void) async -> TurnOutcome {
        lock.withLock { inputs.append(text) }
        if delay > .zero {
            do { try await Task.sleep(for: delay) } catch {
                lock.withLock { cancelled = true }
                return TurnOutcome(messages: [], finalText: "Stopped.", status: .stopped("Stopped."))
            }
        }
        for e in events {
            onEvent(e)
            if gap > .zero { try? await Task.sleep(for: gap) }
        }
        return outcome
    }
}

/// A fake Accessibility node for hands tests.
final class FakeNode: UINode, @unchecked Sendable {
    let role: String
    var subrole: String?
    var title: String?
    var label: String?
    var value: String?
    var placeholder: String?
    var enabled = true
    var frame: CGRect? = CGRect(x: 0, y: 0, width: 80, height: 20)
    var children: [UINode] = []
    var pressed = 0, focused = 0
    var acceptsValue = true
    var onPress: (() -> Void)?

    init(_ role: String, title: String? = nil, value: String? = nil, children: [UINode] = []) {
        self.role = role; self.title = title; self.value = value; self.children = children
    }
    func press() throws { pressed += 1; onPress?() }
    func setValue(_ s: String) throws { if acceptsValue { value = s } }
    func focus() throws { focused += 1 }
}

/// A fake app: serves window trees in order (the last one repeats) and records input.
final class FakeDriver: AppDriver, @unchecked Sendable {
    var trees: [FakeNode]
    var front = true
    /// An app that has no window until a key is pressed (BUG-14).
    var noWindowUntilKey = false
    var appName = "Mail"
    var windowTitle: String?
    /// What reading the window throws, when set (a blocked app, permission off).
    var windowError: Error?
    var visionPoint: CGPoint?
    var visionText = "Subscribe"
    /// What has the keyboard; typing lands here. nil: nothing reports focus.
    var focus: FakeNode? = FakeNode("AXTextArea")
    /// What the app actually takes of the typed text.
    var onType: (String) -> String = { $0 }
    func focused(_ target: String) async -> UINode? { focus }
    private(set) var keys: [String] = [], typed: [String] = [], clicks: [CGPoint] = []
    private var served = 0
    init(_ trees: [FakeNode]) { self.trees = trees }
    func window(_ target: String) async throws -> (app: String, root: UINode) {
        if let windowError { throw windowError }
        if noWindowUntilKey && keys.isEmpty { throw NoWindowError(app: "TextEdit") }
        let t = trees[min(served, trees.count - 1)]; served += 1
        if let windowTitle { t.title = windowTitle }
        return (appName, t)
    }
    var frontName: String?
    func frontApp() async -> String? { frontName ?? appName }
    func bringToFront(_ app: String) async -> Bool { front }
    /// A key that quits the app: after it, reading the window fails as for a closed app.
    var quitsOn: String?
    func key(_ combo: String) async throws { keys.append(combo); if combo == quitsOn { windowError = NoWindowError(app: appName) } }
    func type(_ text: String) async throws { typed.append(text); focus?.value = (focus?.value ?? "") + onType(text) }
    func scroll(_ direction: String, amount: Int, in frame: CGRect?) async throws {}
    func click(at point: CGPoint) async throws { clicks.append(point) }
    func findTextOnScreen(_ words: String, app: String) async throws -> (point: CGPoint, text: String)? { visionPoint.map { ($0, visionText) } }
}

final class Box<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ v: T) { value = v }
    func get() -> T { lock.withLock { value } }
    func update(_ f: (inout T) -> Void) { lock.withLock { f(&value) } }
}
