import AppKit

/// Watches the keyboard for a right-Shift tap, both while other apps are in front (needs Accessibility
/// permission) and while Almost Human's own window has focus.
@MainActor
public final class HotkeyMonitor {
    private let onTap: @MainActor () -> Void
    private var detector = RightShiftTap()
    private var monitors: [Any] = []

    public init(onTap: @escaping @MainActor () -> Void) { self.onTap = onTap }

    public func start() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.handle(e) }
        }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.handle(e) }
            return e
        }) { monitors.append(l) }
    }

    public func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    private func handle(_ e: NSEvent) {
        let kind: KeyEvent.Kind
        if e.type == .keyDown {
            kind = .keyDown
        } else {
            // NX_DEVICERSHIFTKEYMASK: the right Shift key specifically.
            kind = .flags(keyCode: e.keyCode, rightShiftDown: e.modifierFlags.rawValue & 0x4 != 0)
        }
        if detector.feed(KeyEvent(kind: kind, time: e.timestamp)) { onTap() }
    }

    /// Whether macOS lets Almost Human see keys pressed in other apps.
    public static var hasAccessibility: Bool { AXIsProcessTrusted() }
}
