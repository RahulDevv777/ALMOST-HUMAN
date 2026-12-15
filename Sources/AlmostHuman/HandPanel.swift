import AppKit
import QuartzCore
import AlmostHumanMac

/// Her hand on the screen: a soft dot that glides to each button, field or menu she is about to use and pulses as she
/// presses it, so the owner can watch her work (owner, 2026-12-15). It never moves the owner's own pointer, clicks pass
/// through it, and it is left out of screenshots so her own looking never sees it. A glide takes a fifth of a second:
/// seeing her work must not make her slow.
@MainActor
final class HandPanel {
    private var panel: NSPanel?
    private var dot: CALayer?
    private var moved = 0
    private static let size: CGFloat = 34
    static let glide: TimeInterval = 0.2

    func touch(_ rect: CGRect) async {
        guard let primary = NSScreen.screens.first else { return }
        let target = RingPlace.cocoa(rect, primaryHeight: primary.frame.height)
        let middle = CGPoint(x: target.midX, y: target.midY)
        guard NSScreen.screens.contains(where: { $0.frame.contains(middle) }) else { return }
        let frame = CGRect(x: middle.x - Self.size / 2, y: middle.y - Self.size / 2, width: Self.size, height: Self.size)
        let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if let p = panel, p.isVisible, !calm {
            NSAnimationContext.runAnimationGroup({ c in
                c.duration = Self.glide
                c.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                p.animator().setFrame(frame, display: true)
            }, completionHandler: nil)
        } else {
            let p = panel ?? make()
            p.setFrame(frame, display: true)
            p.alphaValue = 0
            p.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup({ c in
                c.duration = 0.12
                p.animator().alphaValue = 1
            }, completionHandler: nil)
        }
        moved += 1
        let this = moved
        try? await Task.sleep(for: .seconds(calm ? 0.05 : Self.glide))
        pulse()
        // Gone a moment after her last touch.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            guard let self, self.moved == this, let p = self.panel else { return }
            NSAnimationContext.runAnimationGroup({ c in
                c.duration = 0.3
                p.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                Task { @MainActor in if self?.moved == this { p.orderOut(nil) } }
            })
        }
    }

    /// A ring that spreads out from the dot, the way a tap looks.
    private func pulse() {
        guard let dot, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let ring = CAShapeLayer()
        ring.frame = dot.bounds
        ring.path = CGPath(ellipseIn: dot.bounds.insetBy(dx: 9, dy: 9), transform: nil)
        ring.fillColor = nil
        ring.strokeColor = NSColor.controlAccentColor.cgColor
        ring.lineWidth = 2
        dot.addSublayer(ring)
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.6
        grow.toValue = 1.9
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.9
        fade.toValue = 0
        let both = CAAnimationGroup()
        both.animations = [grow, fade]
        both.duration = 0.35
        both.timingFunction = CAMediaTimingFunction(name: .easeOut)
        both.isRemovedOnCompletion = false
        both.fillMode = .forwards
        ring.add(both, forKey: "pulse")
        Task {
            try? await Task.sleep(for: .seconds(0.4))
            ring.removeFromSuperlayer()
        }
    }

    private func make() -> NSPanel {
        let r = CGRect(x: 0, y: 0, width: Self.size, height: Self.size)
        let p = NSPanel(contentRect: r, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.level = .statusBar
        p.sharingType = .none
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        let view = NSView(frame: r)
        view.wantsLayer = true
        let holder = CALayer()
        holder.frame = r
        // A soft halo with a firm centre, in the owner's accent colour.
        let halo = CALayer()
        halo.frame = r.insetBy(dx: 4, dy: 4)
        halo.cornerRadius = halo.frame.width / 2
        halo.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
        let core = CALayer()
        core.frame = r.insetBy(dx: 11, dy: 11)
        core.cornerRadius = core.frame.width / 2
        core.backgroundColor = NSColor.controlAccentColor.cgColor
        core.borderColor = NSColor.white.cgColor
        core.borderWidth = 2
        core.shadowColor = NSColor.black.cgColor
        core.shadowOpacity = 0.3
        core.shadowRadius = 3
        core.shadowOffset = CGSize(width: 0, height: -1)
        holder.addSublayer(halo)
        holder.addSublayer(core)
        view.layer?.addSublayer(holder)
        p.contentView = view
        panel = p
        dot = holder
        return p
    }
}
