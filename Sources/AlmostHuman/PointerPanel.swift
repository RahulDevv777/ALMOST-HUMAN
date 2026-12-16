import AppKit
import QuartzCore
import AlmostHumanMac

/// Her pointer (owner, 2026-12-16): a white pointer shaped like the Mac's own, with soft curves, frosted glass under a
/// matte white finish. It slides out from under the notch, glides on a gentle curve to what she points at or clicks,
/// and slides back when she's done. It replaces the red ring and the click dot. It never moves the owner's own
/// pointer, clicks pass through it, and it is left out of screenshots so her own looking never sees it.
/// A glide takes at most about a third of a second: watching her must never make her slow.
@MainActor
final class PointerPanel: RingShower {
    static let shared = PointerPanel()

    private var panel: NSPanel?
    private var body: NSView?
    private var tip: CGPoint?            // where the tip is now, in AppKit screen points; nil while it's home
    private var link: CADisplayLink?
    private var flight: (from: CGPoint, bend: CGPoint, to: CGPoint, start: CFTimeInterval, length: CFTimeInterval, grow: Bool, shrink: Bool)?
    private var landed: CheckedContinuation<Void, Never>?
    private var queue: Task<Void, Never>?
    private var lastUse = 0

    /// The window is a square with the tip at its centre, so the press ripple has room around it.
    private static let box: CGFloat = 76
    private static let pointer = CGSize(width: 26, height: 34)

    // MARK: what the rest of her uses

    /// Points at something she was asked about (the `point` tool). Returns at once if it can be shown; several in a
    /// row are visited one after another.
    func show(_ rect: CGRect, over app: String) async -> Bool {
        guard let primary = NSScreen.screens.first else { return false }
        let target = RingPlace.cocoa(rect, primaryHeight: primary.frame.height)
        let spot = CGPoint(x: target.midX, y: target.midY)
        guard NSScreen.screens.contains(where: { $0.frame.contains(spot) }),
              !RingPlace.covered(rect, app: app, windows: Self.windows()) else { return false }
        enqueue { [weak self] in
            guard let self else { return }
            await self.glide(to: spot)
            self.ripple()
            try? await Task.sleep(for: .seconds(0.9))   // long enough to see before the next
            self.goHomeLater(after: 6)
        }
        return true
    }

    /// Where her hand is about to click or type: waits for the glide, so the click lands as the pointer arrives.
    func touch(_ rect: CGRect) async {
        guard let primary = NSScreen.screens.first else { return }
        let target = RingPlace.cocoa(rect, primaryHeight: primary.frame.height)
        let spot = CGPoint(x: target.midX, y: target.midY)
        guard NSScreen.screens.contains(where: { $0.frame.contains(spot) }) else { return }
        let done = enqueue { [weak self] in
            guard let self else { return }
            await self.glide(to: spot)
            self.press()
            self.goHomeLater(after: 1.8)
        }
        await done.value
    }

    /// A new request: back under the notch.
    func hide() {
        lastUse += 1
        queue?.cancel(); queue = nil
        enqueue { [weak self] in await self?.goHome() }
    }

    // MARK: moving

    @discardableResult
    private func enqueue(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let before = queue
        let t = Task { @MainActor in
            await before?.value
            guard !Task.isCancelled else { return }
            await work()
        }
        queue = t
        return t
    }

    /// Where she comes out: just under the notch on the main screen.
    private static var home: CGPoint {
        let s = NSScreen.screens.first?.frame ?? .zero
        return CGPoint(x: s.midX, y: s.maxY - 30)
    }

    private func glide(to spot: CGPoint) async {
        lastUse += 1
        let p = panel ?? make()
        let from = tip ?? Self.home
        let coming = tip == nil
        if coming { place(at: from); p.alphaValue = 1; p.orderFrontRegardless() }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            place(at: spot); tip = spot; setLook(scale: 1, alpha: 1); return
        }
        await fly(from: from, to: spot, grow: coming, shrink: false)
        tip = spot
    }

    private func goHomeLater(after seconds: Double) {
        let mine = lastUse
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, self.lastUse == mine else { return }
            self.enqueue { [weak self] in
                guard let self, self.lastUse == mine else { return }
                await self.goHome()
            }
        }
    }

    private func goHome() async {
        guard let from = tip, let p = panel else { return }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            await fly(from: from, to: Self.home, grow: false, shrink: true)
        }
        p.orderOut(nil)
        tip = nil
    }

    /// One flight on a gentle curve, eased in and out, drawn every frame by the display.
    private func fly(from: CGPoint, to: CGPoint, grow: Bool, shrink: Bool) async {
        let dx = to.x - from.x, dy = to.y - from.y
        let distance = (dx * dx + dy * dy).squareRoot()
        let length = PointerPath.duration(distance: Double(distance))
        let bend = PointerPath.bend(from: from, to: to)
        landed?.resume(); landed = nil
        flight = (from, bend, to, CACurrentMediaTime(), length, grow, shrink)
        if link == nil, let view = body {
            let l = view.displayLink(target: self, selector: #selector(frame(_:)))
            l.add(to: .main, forMode: .common)
            link = l
        }
        await withCheckedContinuation { landed = $0 }
    }

    @objc private func frame(_ l: CADisplayLink) {
        guard let f = flight else { return }
        let raw = min(1, (CACurrentMediaTime() - f.start) / f.length)
        let t = PointerPath.ease(raw)
        place(at: PointerPath.point(from: f.from, bend: f.bend, to: f.to, t: t))
        if f.grow { setLook(scale: 0.55 + 0.45 * min(1, t * 1.6), alpha: min(1, t * 2.2)) }
        else if f.shrink { setLook(scale: 1 - 0.45 * t, alpha: 1 - t) }
        else { setLook(scale: 1, alpha: 1) }
        if raw >= 1 {
            flight = nil
            link?.invalidate(); link = nil
            landed?.resume(); landed = nil
        }
    }

    private func place(at tipPoint: CGPoint) {
        panel?.setFrameOrigin(CGPoint(x: tipPoint.x - Self.box / 2, y: tipPoint.y - Self.box / 2))
    }

    private func setLook(scale: CGFloat, alpha: CGFloat) {
        guard let layer = body?.layer else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        layer.opacity = Float(alpha)
        CATransaction.commit()
    }

    // MARK: touches

    /// A small press, the way a finger presses a button.
    private func press() {
        guard let layer = body?.layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let a = CAKeyframeAnimation(keyPath: "transform.scale")
        a.values = [1, 0.84, 1]
        a.keyTimes = [0, 0.4, 1]
        a.duration = 0.22
        layer.add(a, forKey: "press")
        ripple()
    }

    /// A soft white ring spreading from the tip.
    private func ripple() {
        guard let host = panel?.contentView?.layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let c = CGPoint(x: Self.box / 2, y: Self.box / 2)
        let ring = CAShapeLayer()
        ring.path = CGPath(ellipseIn: CGRect(x: c.x - 9, y: c.y - 9, width: 18, height: 18), transform: nil)
        ring.fillColor = nil
        ring.strokeColor = NSColor.white.withAlphaComponent(0.95).cgColor
        ring.lineWidth = 2
        ring.shadowColor = NSColor.black.cgColor; ring.shadowOpacity = 0.25; ring.shadowRadius = 2; ring.shadowOffset = .zero
        ring.frame = host.bounds
        host.insertSublayer(ring, at: 0)
        let grow = CABasicAnimation(keyPath: "transform.scale"); grow.fromValue = 0.5; grow.toValue = 2.0
        let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 0.9; fade.toValue = 0
        let both = CAAnimationGroup(); both.animations = [grow, fade]; both.duration = 0.45
        both.timingFunction = CAMediaTimingFunction(name: .easeOut)
        both.isRemovedOnCompletion = false; both.fillMode = .forwards
        ring.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        ring.add(both, forKey: "ripple")
        Task { @MainActor in try? await Task.sleep(for: .seconds(0.5)); ring.removeFromSuperlayer() }
    }

    // MARK: the pointer itself

    private func make() -> NSPanel {
        let r = CGRect(x: 0, y: 0, width: Self.box, height: Self.box)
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
        let host = NSView(frame: r)
        host.wantsLayer = true

        // The pointer's tip sits at the centre of the window; its body hangs down and to the right.
        let size = Self.pointer
        let frame = CGRect(x: Self.box / 2 - PointerPath.tip.x, y: Self.box / 2 - PointerPath.tip.y, width: size.width, height: size.height)
        let body = NSView(frame: frame)
        body.wantsLayer = true
        let shape = PointerPath.shape()

        // A soft shadow so it reads on white pages too.
        let shadow = CAShapeLayer()
        shadow.path = shape
        shadow.fillColor = NSColor.white.cgColor
        shadow.shadowColor = NSColor.black.cgColor
        shadow.shadowOpacity = 0.32
        shadow.shadowRadius = 5
        shadow.shadowOffset = CGSize(width: 0, height: -2)
        body.layer?.addSublayer(shadow)

        // Frosted glass: what's behind shows through, blurred, only inside the pointer's shape.
        let glass = NSVisualEffectView(frame: CGRect(origin: .zero, size: size))
        glass.material = .hudWindow
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.appearance = NSAppearance(named: .aqua)
        glass.maskImage = PointerPath.mask(size: size)
        body.addSubview(glass)

        // The matte white finish on top of the glass, a little brighter at the top.
        let overlay = NSView(frame: CGRect(origin: .zero, size: size))
        overlay.wantsLayer = true
        let matte = CAGradientLayer()
        matte.frame = overlay.bounds
        matte.colors = [NSColor.white.withAlphaComponent(0.93).cgColor, NSColor.white.withAlphaComponent(0.80).cgColor]
        matte.startPoint = CGPoint(x: 0.5, y: 1); matte.endPoint = CGPoint(x: 0.5, y: 0)
        let cut = CAShapeLayer(); cut.path = shape
        matte.mask = cut
        overlay.layer?.addSublayer(matte)
        // A fine edge: a light line inside, a faint dark one outside, so the white never melts into a white page.
        let edge = CAShapeLayer()
        edge.path = shape
        edge.fillColor = nil
        edge.strokeColor = NSColor.black.withAlphaComponent(0.22).cgColor
        edge.lineWidth = 1
        overlay.layer?.addSublayer(edge)
        body.addSubview(overlay)

        host.addSubview(body)
        // Scale and fade around the tip, not the middle.
        body.layer?.anchorPoint = CGPoint(x: PointerPath.tip.x / size.width, y: PointerPath.tip.y / size.height)
        body.layer?.position = CGPoint(x: Self.box / 2, y: Self.box / 2)
        p.contentView = host
        panel = p
        self.body = body
        return p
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
