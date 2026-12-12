import AppKit
import AlmostHumanMac

/// One red ring on the screen. Clicks pass through it and it is left out of screenshots.
@MainActor
final class RingPanel: RingShower {
    private var panel: NSPanel?
    private var drawn = 0

    func show(_ rect: CGRect, over app: String) async -> Bool {
        hide()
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
        panel = p
        let this = drawn
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if self?.drawn == this { self?.hide() }
        }
        return true
    }

    func hide() {
        drawn += 1
        panel?.orderOut(nil)
        panel = nil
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
