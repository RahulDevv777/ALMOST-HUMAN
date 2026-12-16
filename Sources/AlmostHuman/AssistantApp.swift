import os
import AVFoundation
import Combine
import SwiftUI
import AlmostHumanCore
import AlmostHumanMac

@main
struct AssistantApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // Settings live in the dashboard. This scene only exists so the app has one; it is never shown.
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button("Settings…") { delegate.dashboard?.show(page: .brains) }.keyboardShortcut(",")
                }
            }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    lazy var model = AppModel()
    private var panel: OverlayPanel?
    private var notch: NotchPanel?
    private let presence = PresenceModel()
    private var presenceWatch: AnyCancellable?
    private let chime = Chime()
    private var wasAwake = false
    private var chimeWatch: AnyCancellable?
    private var gotItWatch: AnyCancellable?
    private var watch: AnyCancellable?
    private var corner: OverlayPanel?
    private(set) var dashboard: DashboardController?
    private var cornerWatch: AnyCancellable?

    /// Puts up the notch pill, the orb, or neither.
    private func makePill() -> NotchPanel {
        NotchPanel(assistant: model.coordinator) { [weak presence] in presence?.pinned = true }
    }

    private var pillCheck: DispatchWorkItem?
    /// The pill looks after itself: if it should be on screen and isn't, its window is thrown away for a new one.
    private func checkPillSoon() {
        pillCheck?.cancel()
        let check = DispatchWorkItem { [weak self] in
            guard let self, let lost = self.notch, lost.isLost else { return }
            Logger(subsystem: "ai.almosthuman.app", category: "pill").notice("pill window lost: making a new one")
            lost.orderOut(nil)
            self.notch = self.makePill()
            self.showPresence()
        }
        pillCheck = check
        // Long enough for a window just ordered in to be listed.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: check)
    }

    private func showPresence() {
        guard let panel, let notch else { return }
        let m = model, state = m.coordinator.state
        if state == .hidden, presence.pinned { presence.pinned = false }
        if notch.shape.showWords != m.config.voice.showWords { notch.shape.showWords = m.config.voice.showWords }
        // Saying something on her own (the evening reminder): the pill shows, so a voice never comes from nowhere.
        let alone = state == .hidden ? m.saying : nil
        if notch.shape.alone != alone { notch.shape.alone = alone }
        var big: Presence.Big = []
        if presence.boardUp { big.insert(.board) }
        if presence.cardUp { big.insert(.card) }
        if m.confirmer.question != nil { big.insert(.question) }
        if m.typeBox.question != nil { big.insert(.typeBox) }
        if case .error = state { big.insert(.error) }
        if m.status != nil || m.agentNews.notice != nil { big.insert(.notice) }
        if presence.pinned { big.insert(.pinned) }
        let showing = panel.isVisible || notch.shape.open
        // She appears the instant Right Shift is tapped (owner, 2026-12-11: no one-second wait); the voice line stays
        // dim until her ears are open, so that still says when to talk.
        let ears = true
        switch Presence.choose(awake: state != .hidden || alone != nil, mode: m.config.voice.presence, big: big, earsReady: ears, showing: showing) {
        case .none:
            notch.shrink()
            panel.orderOut(nil)
        case .notch:
            panel.orderOut(nil)
            notch.grow()
        case .orb:
            notch.shrink()
            if !panel.isVisible {
                panel.place()
                panel.orderFrontRegardless()
            }
        }
    }

    /// Opening the app again shows the dashboard, never the empty Settings window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        dashboard?.show()
        return false
    }

    /// Once installed, the download's disk is put away, so its "drag to Applications" window stops coming back.
    private func ejectInstaller() {
        guard Bundle.main.bundlePath.hasPrefix("/Applications/") else { return }
        for v in FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil) ?? []
        where v.lastPathComponent.hasPrefix("Almost Human")
            && FileManager.default.fileExists(atPath: v.appendingPathComponent("Almost Human.app").path) {
            try? NSWorkspace.shared.unmountAndEjectDevice(at: v)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Never bring back windows from the last run: only the dashboard opens, once, at launch.
        UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
        let m = model
        dashboard = DashboardController(model: m)
        let panel = OverlayPanel(content: OverlayView(model: m, assistant: m.coordinator, confirmer: m.confirmer, typeBox: m.typeBox, open: { [weak self] in self?.dashboard?.show(page: $0) }), growsUp: true)
        self.panel = panel
        m.cards.bubble = panel
        m.board.clip = { [speech = m.speechQueue] in await speech.clip }
        m.board.note = { [weak m] in m?.boardNote($0) }
        if BoardPictures.enabled { m.board.pictures = m.boardPictures }
        // Her pointer: it glides out from under the notch to what she is about to click (owner, 2026-12-16).
        HandMarker.show = { [weak m] r in
            guard await MainActor.run(body: { m?.config.voice.showHand ?? false }) else { return }
            await PointerPanel.shared.touch(r)
        }
        // The picture library is read in the background now, so the first drawing doesn't wait for it.
        Task.detached(priority: .utility) { _ = SketchLibrary.shared }
        // Swiggy's payment page (the QR code the owner scans) opens in their default browser.
        m.connections.onOpen { url in Task { @MainActor in NSWorkspace.shared.open(url) } }
        watch = m.typeBox.$question.sink { [weak panel] box in
            guard let panel else { return }
            // The type box takes the keyboard, so what they type goes straight into it.
            if box != nil { DispatchQueue.main.async { if !panel.isVisible { panel.place() }; NSApp.activate(ignoringOtherApps: true); panel.makeKeyAndOrderFront(nil) } }
        }
        // Notch or orb: quick things in the pill out of the notch, big things bring the orb down (Settings can keep
        // the orb only). Read after the change has landed, so every value is the new one.
        let presence = self.presence
        m.board.shown = { [weak presence] up in presence?.boardUp = up }
        m.cards.shown = { [weak presence] up in presence?.cardUp = up }
        self.notch = makePill()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkPillSoon() }
        }
        let changes: [AnyPublisher<Void, Never>] = [
            m.coordinator.$state.map { _ in () }.eraseToAnyPublisher(),
            m.coordinator.$micReady.map { _ in () }.eraseToAnyPublisher(),
            m.confirmer.$question.map { _ in () }.eraseToAnyPublisher(),
            m.typeBox.$question.map { _ in () }.eraseToAnyPublisher(),
            m.$status.map { _ in () }.eraseToAnyPublisher(),
            m.$agentNews.map { _ in () }.eraseToAnyPublisher(),
            m.$config.map { _ in () }.eraseToAnyPublisher(),
            m.$saying.map { _ in () }.eraseToAnyPublisher(),
            presence.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
        ]
        chimeWatch = m.coordinator.$state.receive(on: DispatchQueue.main).sink { [weak self, weak m] state in
            guard let self, let m else { return }
            let awake = state != .hidden
            if let cue = Cue.on(wasAwake: self.wasAwake, isAwake: awake, enabled: m.config.voice.sounds) { self.chime.play(cue) }
            self.wasAwake = awake
        }
        // "Got it": a soft tap the moment her ears close on real words, the way a person nods before they start.
        gotItWatch = m.coordinator.$heard.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self, weak m] heard in
            guard let self, let m, m.config.voice.sounds, GotIt.should(heard: heard) else { return }
            self.chime.play(.gotIt)
        }
        presenceWatch = Publishers.MergeMany(changes).receive(on: DispatchQueue.main).sink { [weak self] in self?.showPresence(); self?.checkPillSoon() }
        let corner = OverlayPanel(content: AgentCornerView(model: m))
        self.corner = corner
        // After the change has been drawn, so the panel is sized to what is in it now.
        cornerWatch = m.$agentItems.receive(on: DispatchQueue.main).sink { [weak corner] items in
            guard let corner else { return }
            if items.isEmpty { return corner.orderOut(nil) }
            DispatchQueue.main.async {
                corner.placeTop()
                corner.orderFrontRegardless()
            }
        }
        // A new user is walked through permissions and keys by the setup guide, so nothing pops up ahead of it.
        let introduced = m.config.persona.introduced
        if introduced, AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        }
        // Opening Almost Human from Applications or Spotlight shows the dashboard first, at once (not after the Keychain is read).
        dashboard?.show()
        // The empty Settings window macOS brings back from the last run is closed: only the dashboard opens.
        for delay in [0.1, 0.5, 1.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                NSApp.windows.filter { $0.title == "Almost Human Settings" }.forEach { $0.close() }
            }
        }
        // macOS can bring that empty window up again later (reopening the app, a permission box closing): close it then too.
        NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: .main) { note in
            guard let w = note.object as? NSWindow else { return }
            MainActor.assumeIsolated { if w.isVisible, w.title == "Almost Human Settings" { w.close() } }
        }
        ejectInstaller()
        // With no key yet, the dashboard moves to Brains so the key can be added.
        Task { @MainActor in
            let none = await m.keys.noneSaved(["nvidia", "gemini"])
            m.settleBrain()
            if introduced, none, m.config.routing.main == nil { self.dashboard?.show(page: .brains) }
        }
    }
}
