import AppKit
import SwiftUI
import AlmostHumanCore
import AlmostHumanMac

/// Almost Human's body: a dark glass sphere with a bright rim and a soft glow, and a face. Her eyes follow the mouse when it is
/// near, blink, wink and show what she is doing. The Commander wears a cap with a star; the Butler a tie.
struct OrbView: View {
    let state: AssistantState
    let level: Float
    /// She is waiting for a yes or no.
    var waiting = false
    /// What the owner's words just meant.
    var mood = OrbMood.none

    @State private var animator = OrbAnimator()
    @State private var probe = ScreenProbe()
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let pose = animator.step(now: t, OrbInput(activity: activity, level: Double(level), waiting: waiting, pointer: probe.pointer(), calm: calm, mood: mood))
            Canvas { ctx, size in
                OrbPainter(style: style, state: state, calm: calm).draw(&ctx, size: size, t: t, pose: pose)
            }
        }
        .background(ProbeView(probe: probe))
        .accessibilityElement()
        .accessibilityLabel("Almost Human")
    }

    private var activity: OrbActivity {
        switch state {
        case .hidden, .idle: .idle
        case .listening: .listening
        case .thinking: .thinking
        case .speaking: .speaking
        case .error: .error
        }
    }

    private var style: OrbStyle { Self.style }

    /// Black and white (the owner's choice).
    static let style: OrbStyle = {
        OrbStyle(glow: (0.86, 0.86, 0.86), second: (0.55, 0.55, 0.55), deep: (0.035, 0.035, 0.035),
                 wash1: (0.30, 0.30, 0.30), wash2: (0.18, 0.18, 0.18), third: (0.62, 0.62, 0.62), spark: (0.92, 0.92, 0.92))
    }()
}

typealias RGB = (Double, Double, Double)

struct OrbStyle {
    /// glow: the rim and main aura. second, third: the other colours of the aura. deep: the dark body. wash1, wash2: the colours seen inside.
    let glow: RGB, second: RGB, deep: RGB, wash1: RGB, wash2: RGB, third: RGB, spark: RGB
}

private extension Color {
    init(_ c: RGB, _ a: Double = 1) { self.init(red: c.0, green: c.1, blue: c.2, opacity: a) }
}

/// Finds the orb on the screen, so the mouse can be measured against it.
private final class ScreenProbe {
    weak var view: NSView?

    /// The mouse as a direction from the orb's centre, if it is within about 5 cm; nil otherwise.
    @MainActor func pointer() -> CGVector? {
        guard let view, let window = view.window else { return nil }
        let rect = window.convertToScreen(view.convert(view.bounds, to: nil))
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? window.screen
        var mm = 0.0
        if let id = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID { mm = CGDisplayScreenSize(id).width }
        let radius = OrbGaze.radius(pointsWide: Double(screen?.frame.width ?? 0), millimetresWide: mm)
        return OrbGaze.direction(dx: Double(mouse.x - rect.midX), dy: Double(rect.midY - mouse.y), radius: radius)
    }
}

private struct ProbeView: NSViewRepresentable {
    let probe: ScreenProbe
    func makeNSView(context: Context) -> NSView { let v = NSView(); probe.view = v; return v }
    func updateNSView(_ v: NSView, context: Context) { probe.view = v }
}

struct OrbPainter {
    let style: OrbStyle, state: AssistantState, calm: Bool

    /// A glow that fades smoothly to nothing at `radius`, so it never ends in a visible edge.
    private func fade(_ color: RGB, _ strength: Double, _ curve: Double = 1.9) -> Gradient {
        Gradient(stops: (0...12).map { i in
            let u = Double(i) / 12
            return .init(color: Color(color, strength * pow(1 - u, curve)), location: u)
        })
    }

    func draw(_ ctx: inout GraphicsContext, size: CGSize, t: Double, pose: OrbPose) {
        let half = min(size.width, size.height) / 2
        let R = half * 0.58
        let mid = CGPoint(x: size.width / 2, y: size.height / 2)
        // She floats, and her whole body turns a little toward where she looks.
        let fx = (calm ? 0 : sin(t * 0.45) * 0.05) + pose.gaze.dx * 0.09
        let fy = (calm ? 0 : sin(t * 0.7 + 1) * 0.07) + pose.gaze.dy * 0.06
        let c = CGPoint(x: mid.x + (fx + pose.shake.dx) * R, y: mid.y - R * 0.1 + (fy + pose.shake.dy) * R)
        let r = R * pose.bodyScale
        func circle(_ p: CGPoint, _ rad: CGFloat) -> Path { Path(ellipseIn: CGRect(x: p.x - rad, y: p.y - rad, width: rad * 2, height: rad * 2)) }
        var glow = style.glow
        if case .error = state { glow = (0.92, 0.45, 0.50) }

        // Body: a dark glass ball. Colour shows inside as soft washes, violet-blue above and warm below on the right.
        let body = circle(c, r)
        ctx.fill(body, with: .color(Color(style.deep)))
        // Broad, smooth washes: violet-blue from the top left, warm colour from the bottom right. Matte: no hot spots.
        ctx.drawLayer { l in
            l.clip(to: body)
            let top = CGPoint(x: c.x - r * 0.2, y: c.y - r * 0.85)
            l.fill(circle(top, r * 1.5), with: .radialGradient(fade(style.wash1, 0.8, 1.15), center: top, startRadius: 0, endRadius: r * 1.5))
            let low = CGPoint(x: c.x + r * 0.55, y: c.y + r * 0.75)
            l.fill(circle(low, r * 1.45), with: .radialGradient(fade(style.wash2, 0.85, 1.15), center: low, startRadius: 0, endRadius: r * 1.45))
            // A faint, even veil of light over everything gives the frosted finish.
            l.fill(body, with: .color(.white.opacity(0.035)))
        }
        ink(&ctx, body, c, r, t, pose)
        // Depth: the ball darkens toward its edge, so it reads as a sphere, not a disc.
        ctx.fill(body, with: .radialGradient(Gradient(stops: [.init(color: .black.opacity(0), location: 0.55), .init(color: .black.opacity(0.42), location: 1)]),
                                             center: CGPoint(x: c.x - r * 0.12, y: c.y - r * 0.18), startRadius: 0, endRadius: r * 1.08))
        // The thick frosted rim: bright lavender at the top left, thinning to a tinted glint at the bottom right.
        let rimW = r * 0.07
        let rim = circle(c, r - rimW / 2)
        ctx.stroke(rim, with: .linearGradient(Gradient(stops: [
            .init(color: Color(mix(glow, (1, 1, 1), 0.25), 0.92), location: 0),
            .init(color: Color(glow, 0.62), location: 0.5),
            .init(color: Color(mix(style.third, glow, 0.5), 0.5), location: 1)]),
                                               startPoint: CGPoint(x: c.x - r, y: c.y - r), endPoint: CGPoint(x: c.x + r, y: c.y + r)), lineWidth: rimW)
        ctx.stroke(circle(c, r - rimW), with: .color(.white.opacity(0.07)), lineWidth: r * 0.012)

        cheeks(&ctx, c, r, pose)
        face(&ctx, c, r, pose)
        marks(&ctx, c, r, pose)
        sparkles(&ctx, c, R, t, pose)
    }

    // MARK: Glass and ink

    /// Her living ink: soft ribbons of her colours drifting inside the glass. Slow when idle, rising toward the top as
    /// she listens, swirling round while she thinks, and pulsing with her voice when she speaks.
    private func ink(_ ctx: inout GraphicsContext, _ body: Path, _ c: CGPoint, _ r: CGFloat, _ t: Double, _ pose: OrbPose) {
        let speed: Double, swirl: Double, lift: Double
        switch state {
        case .listening: speed = 0.7; swirl = 0; lift = -0.18 * (0.4 + pose.energy)
        case .thinking: speed = 1.1; swirl = 0.9; lift = 0
        case .speaking: speed = 0.9; swirl = 0; lift = 0
        default: speed = 0.32; swirl = 0; lift = 0
        }
        let tt = calm ? 0 : t
        let colours: [RGB] = [style.glow, style.third, style.second]
        ctx.drawLayer { l in
            l.clip(to: body)
            l.blendMode = .plusLighter
            l.addFilter(.blur(radius: r * 0.1))
            if swirl > 0 {
                l.translateBy(x: c.x, y: c.y); l.rotate(by: .radians(tt * swirl)); l.translateBy(x: -c.x, y: -c.y)
            }
            for (k, col) in colours.enumerated() {
                let kk = Double(k)
                let pulse = state == .speaking ? 0.55 + 0.9 * pose.energy * (0.6 + 0.4 * sin(tt * 9 + kk * 2)) : 0.5
                var p = Path()
                for i in 0...24 {
                    let u = Double(i) / 24
                    let x = c.x - r * 1.1 + r * 2.2 * u
                    let y = c.y + r * ((kk - 1) * 0.34 + lift
                        + 0.22 * pulse * sin(u * 5.2 + tt * speed * (1 + 0.3 * kk) + kk * 2.1)
                        + 0.08 * sin(u * 11 - tt * speed * 1.7 + kk))
                    if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                }
                l.stroke(p, with: .color(Color(col, 0.34 + 0.18 * pulse)), style: StrokeStyle(lineWidth: r * (0.16 + 0.06 * pulse), lineCap: .round, lineJoin: .round))
            }
        }
    }

    /// Light on glass: a soft window of light at the top left, a sharp glint in it, and light bent through the bottom
    /// right of the ball.
    private func glass(_ ctx: inout GraphicsContext, _ body: Path, _ c: CGPoint, _ r: CGFloat) {
        ctx.drawLayer { l in
            l.clip(to: body)
            let spot = CGRect(x: c.x - r * 0.72, y: c.y - r * 0.86, width: r * 0.95, height: r * 0.52)
            l.addFilter(.blur(radius: r * 0.06))
            l.fill(Path(ellipseIn: spot), with: .linearGradient(Gradient(colors: [.white.opacity(0.2), .white.opacity(0)]),
                                                                startPoint: CGPoint(x: spot.midX, y: spot.minY), endPoint: CGPoint(x: spot.midX, y: spot.maxY)))
        }
        ctx.fill(Path(ellipseIn: CGRect(x: c.x - r * 0.5, y: c.y - r * 0.7, width: r * 0.13, height: r * 0.07)), with: .color(.white.opacity(0.55)))
        var caustic = Path()
        caustic.addArc(center: c, radius: r * 0.84, startAngle: .degrees(20), endAngle: .degrees(75), clockwise: false)
        ctx.drawLayer { l in
            l.addFilter(.blur(radius: r * 0.035))
            l.stroke(caustic, with: .color(Color(mix(style.third, (1, 1, 1), 0.4), 0.45)), style: StrokeStyle(lineWidth: r * 0.05, lineCap: .round))
        }
    }

    /// While she listens, soft rings leave her edge, stronger the louder the voice she hears.
    private func ripples(_ ctx: inout GraphicsContext, _ c: CGPoint, _ r: CGFloat, _ t: Double, _ pose: OrbPose) {
        guard state == .listening, !calm else { return }
        for k in 0..<3 {
            let phase = (t * 0.55 + Double(k) / 3).truncatingRemainder(dividingBy: 1)
            let rad = r * (1.02 + 0.42 * phase)
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - rad, y: c.y - rad, width: rad * 2, height: rad * 2)),
                       with: .color(Color(style.glow, (1 - phase) * (0.12 + 0.4 * pose.energy))), lineWidth: r * 0.02)
        }
    }

    // MARK: Face

    private func face(_ ctx: inout GraphicsContext, _ c: CGPoint, _ r: CGFloat, _ pose: OrbPose) {
        let w = r * 0.30, h = r * 0.58
        let move = CGPoint(x: pose.gaze.dx * r * 0.24, y: pose.gaze.dy * r * 0.17)
        // The whole face turns a little with the eyes, as on a ball.
        let centre = CGPoint(x: c.x + pose.gaze.dx * r * 0.07, y: c.y + pose.gaze.dy * r * 0.05 - r * 0.02)
        for side in [-1.0, 1.0] {
            let open = side < 0 ? pose.openL : pose.openR
            let squeeze = 1 - 0.2 * abs(pose.gaze.dx) * (side * pose.gaze.dx > 0 ? 1 : 0.4)
            let ew = w * squeeze
            let eh = max(r * 0.075 * (1 - 0.3 * pose.anger), h * pose.height * min(open, 1.3))
            let p = CGPoint(x: centre.x + side * r * 0.30 + move.x, y: centre.y + move.y)
            var e = ctx
            e.translateBy(x: p.x, y: p.y)
            e.rotate(by: .radians(side * pose.tilt))
            let pill = Path(roundedRect: CGRect(x: -ew / 2, y: -eh / 2, width: ew, height: eh), cornerRadius: min(ew, eh) / 2)
            // A soft light around the eye.
            e.drawLayer { l in
                l.addFilter(.blur(radius: r * 0.07))
                l.fill(pill, with: .color(Color(style.glow, 0.12 * (1 - pose.smile))))
            }
            // The eye. A smile cuts a rising curve into its lower edge, so the bar bends into an arch without a swap.
            e.drawLayer { l in
                l.fill(pill, with: .linearGradient(Gradient(colors: [Color(mix(style.glow, (1, 1, 1), 0.55), 0.94), Color(mix(style.glow, (0.7, 0.7, 0.85), 0.3), 0.86)]),
                                                  startPoint: CGPoint(x: 0, y: -eh / 2), endPoint: CGPoint(x: 0, y: eh / 2)))
                if pose.smile > 0.01 {
                    l.blendMode = .destinationOut
                    let s = pose.smile
                    let cut = Path(ellipseIn: CGRect(x: -ew * 1.1, y: eh * (0.5 - 0.62 * s) , width: ew * 2.2, height: eh * 1.1))
                    l.fill(cut, with: .color(.black))
                }
            }
        }
    }

    /// Thin white lines: brows (slanted when cross, lifted when surprised or asking), the little cross of a huff, the
    /// "!" ticks of waking up, and, for the Almost Human look only, pink cheeks.
    private func marks(_ ctx: inout GraphicsContext, _ c: CGPoint, _ r: CGFloat, _ pose: OrbPose) {
        let centre = CGPoint(x: c.x + pose.gaze.dx * r * 0.07, y: c.y + pose.gaze.dy * r * 0.05 - r * 0.02)
        let line = r * 0.04
        let strong = max(pose.anger, pose.lift)
        if strong > 0.02 {
            for side in [-1.0, 1.0] {
                let ex = centre.x + side * r * 0.30 + pose.gaze.dx * r * 0.24
                let ey = centre.y - r * 0.40 - pose.lift * r * 0.10 + pose.anger * r * 0.13 + pose.gaze.dy * r * 0.17
                var b = ctx
                b.translateBy(x: ex, y: ey)
                // Left brow: rotating clockwise puts its inner end down.
                b.rotate(by: .radians(-side * (pose.anger * 0.5 - pose.lift * 0.12)))
                var p = Path()
                p.move(to: CGPoint(x: -r * 0.19, y: 0)); p.addLine(to: CGPoint(x: r * 0.19, y: 0))
                b.stroke(p, with: .color(.white.opacity(0.9 * min(1, strong * 1.4))), style: StrokeStyle(lineWidth: line, lineCap: .round))
            }
        }
        if pose.anger > 0.05 {
            // The cross of four thin arcs at the upper right, like a vein.
            let m = CGPoint(x: c.x + r * 0.72, y: c.y - r * 0.68), rad = r * 0.17
            for i in 0..<4 {
                let a = Double(i) * .pi / 2 + .pi / 4
                var p = Path()
                p.addArc(center: CGPoint(x: m.x + cos(a) * rad * 0.9, y: m.y + sin(a) * rad * 0.9), radius: rad * 0.8,
                         startAngle: .radians(a + .pi - 0.9), endAngle: .radians(a + .pi + 0.9), clockwise: false)
                ctx.stroke(p, with: .color(.white.opacity(0.9 * pose.anger)), style: StrokeStyle(lineWidth: line * 0.9, lineCap: .round))
            }
        }
        if pose.alert > 0.02 {
            for i in 0..<5 {
                let a = -Double.pi / 2 + (Double(i) - 2) * 0.42
                let from = r * (1.16 + 0.1 * (1 - pose.alert)), to = r * (1.2 + 0.18 * pose.alert + (i % 2 == 0 ? 0.08 : 0))
                var p = Path()
                p.move(to: CGPoint(x: c.x + cos(a) * from, y: c.y + sin(a) * from))
                p.addLine(to: CGPoint(x: c.x + cos(a) * to, y: c.y + sin(a) * to))
                ctx.stroke(p, with: .color(.white.opacity(0.85 * pose.alert)), style: StrokeStyle(lineWidth: line * 1.1, lineCap: .round))
            }
        }
    }

    private func cheeks(_ ctx: inout GraphicsContext, _ c: CGPoint, _ r: CGFloat, _ pose: OrbPose) {
        guard pose.blush > 0.01 else { return }
        for side in [-1.0, 1.0] {
            let p = CGPoint(x: c.x + side * r * 0.52 + pose.gaze.dx * r * 0.1, y: c.y + r * 0.30 + pose.gaze.dy * r * 0.06)
            let rad = r * 0.26
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - rad, y: p.y - rad * 0.7, width: rad * 2, height: rad * 1.4)),
                     with: .radialGradient(fade((1.0, 0.55, 0.68), 0.95 * pose.blush),
                                           center: p, startRadius: 0, endRadius: rad))
            // Three little slanted strokes, as drawn in comics.
            for k in 0..<3 {
                var l = Path()
                let x = p.x - rad * 0.3 + Double(k) * rad * 0.3
                l.move(to: CGPoint(x: x, y: p.y + rad * 0.2)); l.addLine(to: CGPoint(x: x + rad * 0.12, y: p.y - rad * 0.12))
                ctx.stroke(l, with: .color(.white.opacity(0.7 * pose.blush)), style: StrokeStyle(lineWidth: r * 0.025, lineCap: .round))
            }
        }
    }

    // MARK: Sparkles

    /// The little lights around her. While she speaks or thinks they glide down into one straight row below her and
    /// dance: with her voice when she speaks, in a slow gentle wave when she thinks.
    private func sparkles(_ ctx: inout GraphicsContext, _ c: CGPoint, _ R: CGFloat, _ t: Double, _ pose: OrbPose) {
        let g = pose.dots * pose.dots * (3 - 2 * pose.dots)
        for i in 0..<7 {
            let f = Double(i)
            let a = f * 0.9 + (calm ? 0 : t * (0.05 + 0.02 * f))
            let d = R * (1.2 + 0.28 * (f.truncatingRemainder(dividingBy: 3)) / 2)
            let orbit = CGPoint(x: c.x + cos(a) * d, y: c.y + sin(a) * d * 0.9)
            let row = CGPoint(x: c.x + (f - 3) * R * 0.2, y: c.y + R * 1.58)
            let p = CGPoint(x: orbit.x + (row.x - orbit.x) * g, y: orbit.y + (row.y - orbit.y) * g)
            let tw = calm ? 0.5 : 0.5 + 0.5 * sin(t * (0.8 + f * 0.3) + f)
            let s = 1.2 + 0.4 * f.truncatingRemainder(dividingBy: 3)
            let loud = 0.3 + 0.7 * pose.energy
            let talk = (0.5 + 0.5 * sin(t * 7.5 + f * 1.3)) * loud
            let think = 0.5 + 0.5 * sin(t * 2.4 - f * 0.8)
            let wave = calm ? 0.4 : talk * pose.speak + think * 0.7 * (1 - pose.speak)
            // They stay little round dots; in the row they bob up and down, higher when the voice is louder.
            let w = s * 2 * (1 + 0.35 * g)
            let bob = g * R * (0.03 + 0.16 * wave)
            let alpha = ((0.35 + 0.6 * tw) * (0.6 + 0.4 * pose.aura)) * (1 - g) + 0.9 * g
            let shape = Path(ellipseIn: CGRect(x: p.x - w / 2, y: p.y - bob - w / 2, width: w, height: w))
            ctx.fill(shape, with: .color((i % 2 == 0 ? Color(style.spark) : Color.white).opacity(alpha)))
        }
    }

    private func mix(_ a: RGB, _ b: RGB, _ k: Double) -> RGB { (a.0 + (b.0 - a.0) * k, a.1 + (b.1 - a.1) * k, a.2 + (b.2 - a.2) * k) }
}
