import Combine
import Foundation
import AlmostHumanCore
import AlmostHumanMac

/// Phone calls for Almost Human. All of it is additive: with the switch off nothing here starts, and the Mac conversation is untouched.
/// The call engine is a separate program (phone-helper, its own licence); this class only starts it.
@MainActor
final class PhoneModel: ObservableObject {
    @Published private(set) var status = "Off"
    @Published private(set) var hasPassword = false

    nonisolated static let keyName = "phone-line"
    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Almost Human/phone", isDirectory: true)
    }
    static var helper: URL { folder.appendingPathComponent("almost-human-phone-helper") }

    private final class Held<T>: @unchecked Sendable {
        private let lock = NSLock(); private var v: T
        init(_ v: T) { self.v = v }
        var value: T { get { lock.withLock { v } } set { lock.withLock { v = newValue } } }
    }

    private var bridge: PhoneBridge?
    private var scheduler: CallScheduler?
    /// Told when a call starts or ends, so the rest of Almost Human can keep out of the way.
    var onCallChange: ((Bool) -> Void)?
    /// Steps of a call for the activity log (never words).
    var onNote: ((String) -> Void)?
    /// Keeps a call for when a background agent ends; the agent's number, or nil.
    var afterAgent: (@Sendable (String, Int64?) async -> Int64?)?
    private var applied = PhoneSettings()
    private var starting = false
    private let settings = Held(PhoneSettings())
    private let macBusy = Held(false)
    private let keys: SavedKeys
    private let brain: AgentBrain
    private let transcriber: Transcriber
    private let synth: Synthesizer
    private var watch: AnyCancellable?

    init(keys: SavedKeys, brain: AgentBrain, transcriber: Transcriber, synth: Synthesizer, coordinator: TurnCoordinator) {
        self.keys = keys; self.brain = brain; self.transcriber = transcriber; self.synth = synth
        let busy = macBusy
        // No call is placed or answered while she is thinking or speaking to the owner on the Mac.
        watch = coordinator.$state.sink { busy.value = ($0 == .thinking || $0 == .speaking) }
    }

    /// Starts, restarts or stops the line to match the settings. Called at launch and whenever settings are saved.
    func apply(_ s: PhoneSettings) {
        settings.value = s
        let keys = self.keys
        // The Keychain is only touched once the owner has switched the phone on.
        if s.enabled {
            Task { [weak self] in
                let has = await Task.detached { keys.key(for: PhoneModel.keyName) != nil }.value
                self?.hasPassword = has
            }
        }
        let changed = (s.lineName, s.ownerLine, s.domain, s.enabled) != (applied.lineName, applied.ownerLine, applied.domain, applied.enabled)
        applied = s
        guard changed || bridge == nil else { return }
        if let b = bridge { Task { await b.stop() }; bridge = nil }
        guard s.enabled else { status = "Off"; if let sc = scheduler { Task { await sc.cancelAll() } }; return }
        guard s.isReady else { status = "Fill in both line names"; return }
        Task { await startBridge() }
    }

    func savePassword(_ pw: String) {
        let k = pw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        try? keys.save(k, for: Self.keyName)
        hasPassword = true
        // A new password: start again with it.
        if let b = bridge { Task { await b.stop() }; bridge = nil }
        applied = PhoneSettings()
        apply(settings.value)
    }

    func removePassword() {
        try? keys.delete(for: Self.keyName)
        hasPassword = false
        if let b = bridge { Task { await b.stop() }; bridge = nil }
        status = settings.value.enabled ? "Add the line password" : "Off"
    }

    private func startBridge() async {
        guard !starting, bridge == nil else { return }
        starting = true; defer { starting = false }
        guard FileManager.default.isExecutableFile(atPath: Self.helper.path) else {
            status = "The phone engine isn't installed. Run scripts/install-phone.sh once."; return
        }
        let keys = self.keys
        guard let pw = await Task.detached(operation: { keys.key(for: PhoneModel.keyName) }).value, !pw.isEmpty else {
            status = "Add the line password"; return
        }
        guard settings.value.isReady else { return }
        do {
            let line = try HelperProcess(executable: Self.helper, password: pw)
            let brain = self.brain, transcriber = self.transcriber
            let box = settings, busy = macBusy
            let b = PhoneBridge(line: line, settings: { box.value }, brain: brain,
                                transcribe: { try await transcriber.transcribe($0) }, synth: synth, busy: { busy.value },
                                onStatus: { [weak self] s in Task { @MainActor in self?.show(s) } },
                                onCall: { [weak self] on in Task { @MainActor in self?.onCallChange?(on) } },
                                beforeTurn: {
                                    brain.note("phone call: the owner is talking to you by phone, away from the Mac. Answer in one or two short, plain sentences with no lists, and say any result out loud. They can't see the screen or any card.")
                                },
                                onNote: { [weak self] n in Task { @MainActor in self?.onNote?(n) } })
            bridge = b
            await b.start()
        } catch { status = "The phone engine wouldn't start." }
    }

    private func show(_ s: PhoneBridge.Status) {
        switch s {
        case .off: status = settings.value.enabled ? "Stopped" : "Off"
        case .starting: status = "Connecting…"
        case .ready: status = "Ready: it can call you, and you can call it"
        case .inCall: status = "On a call"
        case .trouble(let m): status = m.isEmpty ? "Trouble with the line" : "Trouble: \(m)"
        }
    }

    // MARK: Used by the rest of Almost Human

    /// A yes/no put to the owner on the call. nil when there is no call (the card on the Mac decides then).
    func ask(_ question: String) async -> Bool? {
        guard let b = bridge else { return nil }
        return await b.askYesNo(question)
    }

    /// Rings the owner with `opening`. False when the line can't take it.
    func callOwner(opening: String, reading: [String] = [], ask: String? = nil, defaultAnswer: WatchAnswer = .keep,
                   every: TimeInterval = 300, done: (@Sendable (CallOutcome) -> Void)? = nil) async -> Bool {
        guard let b = bridge else { return false }
        return await b.callOwner(opening: opening, reading: reading, ask: ask, defaultAnswer: defaultAnswer, every: every, done: done)
    }

    /// The "call me" tool. While the line isn't set up it only says so, so she doesn't try other ways.
    func callTool() -> ToolSpec? {
        guard settings.value.isReady else { return PhoneTool.notSetUp() }
        let place: @Sendable (String) async -> Bool = { [weak self] line in
            guard let b = await self?.bridge else { return false }
            return await b.callOwner(opening: line)
        }
        let later = scheduler ?? CallScheduler(place: place)
        scheduler = later
        let after = afterAgent
        return PhoneTool.make(place: place, later: { line, minutes in await later.schedule(line, minutes: minutes) }, afterAgent: after)
    }
}
