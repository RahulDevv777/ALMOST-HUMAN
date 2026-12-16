import AppKit
import AlmostHumanMac

/// One red ring on the screen. Clicks pass through it and it is left out of screenshots.
@MainActor
final class RingPanel: RingShower {
    /// Rings drawn together stay up together ("show me all five", 2026-12-16: each ring hid the one before). A ring from
    /// an earlier request goes when a new one comes.
    private var panels: [(panel: NSPanel, at: Date, id: Int)] = []
    private var drawn = 0

    func show(_ rect: CGRect, over app: String) async -> Bool {
        let now = Date()
        for old in panels where RingGroup.stale(drawnAt: old.at, now: now) { old.panel.orderOut(nil) }
        panels.removeAll { RingGroup.stale(drawnAt: $0.at, now: now) }
        guard let primary = NSScreen.screens.first else { return false }
        let target = RingPlace.cocoa(rect, primaryHeight: primary.frame.height)
        let middle = CGPoint(x: target.midX, y: target.midY)
        guard NSScreen.screens.contains(where: { $0.frame.contains(middle) }),
              !RingPlace.covered(rect, app: app, windows: Self.windows()) else { return false }
        let frame = target.insetBy(dx: -10, dy: -10)
        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.level = .statusBar
        p.sharingType = .none
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        view.layer?.borderWidth = 4
        view.layer?.borderColor = NSColor.systemRed.cgColor
        view.layer?.cornerRadius = min(frame.height / 2, 18)
        p.contentView = view
        p.setFrame(frame, display: true)
        p.orderFrontRegardless()
        drawn += 1
        let this = drawn
        panels.append((p, now, this))
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard let self, let i = self.panels.firstIndex(where: { $0.id == this }) else { return }
            self.panels[i].panel.orderOut(nil)
            self.panels.remove(at: i)
        }
        return true
    }

    func hide() {
        for r in panels { r.panel.orderOut(nil) }
        panels = []
    }

    /// Ordinary and floating windows, front to back.
    private static func windows() -> [(owner: String, frame: CGRect)] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { w in
            guard let layer = w[kCGWindowLayer as String] as? Int, (0...3).contains(layer),
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.1,
                  let owner = w[kCGWindowOwnerName as String] as? String,
                  let bounds = w[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return (owner, frame)
        }
    }
}
