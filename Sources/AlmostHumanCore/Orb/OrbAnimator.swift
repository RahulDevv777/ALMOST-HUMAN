import Foundation

/// How the orb's face looks right now. Everything is a plain number, so it can be tested without drawing.
public struct OrbPose: Equatable, Sendable {
    /// Where the eyes look: -1...1 across, -1 (up) ... 1 (down).
    public var gaze = CGVector.zero
    /// 0 closed ... 1 normal ... 1.3 wide, for each eye.
    public var openL = 1.0, openR = 1.0
    /// Eye size scales.
    public var height = 1.0, width = 1.0
    /// 0 = round-ended bars, 1 = happy arches.
    public var smile = 0.0
    /// Radians; positive droops the outer corners (sad), negative lifts them.
    public var tilt = 0.0
    /// A tremble, in fractions of the orb's radius.
    public var shake = CGVector.zero
    /// How strong the glow around her is, 0...1.
    public var aura = 0.3
    public var bodyScale = 1.0
    /// 0...1: cross, slanted brows and thin squinting eyes, like a huff.
    public var anger = 0.0
    /// 0...1: eyebrows raised (a question, a surprise).
    public var lift = 0.0
    /// 0...1: pink cheeks.
    public var blush = 0.0
    /// 0...1: the "!" ticks that burst out when she wakes to talk to you.
    public var alert = 0.0
    /// 0...1: the little dots around her gather into a straight row below her, while she speaks or thinks.
    public var dots = 0.0
    /// 0 = the row sways gently (thinking), 1 = it dances with her voice (speaking).
    public var speak = 0.0
    /// 0...1: how loud the voice is, eased.
    public var energy = 0.0
    public init() {}
}

public enum OrbActivity: Sendable, Equatable { case idle, listening, thinking, speaking, error }

public struct OrbInput: Sendable {
    public var activity: OrbActivity
    /// The owner's voice level, 0...1.
    public var level: Double
    /// She is waiting for a yes or no.
    public var waiting: Bool
    /// Where the mouse is, as a direction from the orb (see `OrbGaze`), or nil when it is not near.
    public var pointer: CGVector?
    /// Reduce Motion: no trembling, no winking, no wandering looks.
    public var calm: Bool
    /// What the owner's words just meant (see `OrbMood.read`).
    public var mood: OrbMood

    public init(activity: OrbActivity, level: Double = 0, waiting: Bool = false, pointer: CGVector? = nil, calm: Bool = false, mood: OrbMood = .none) {
        self.activity = activity; self.level = level; self.waiting = waiting; self.pointer = pointer; self.calm = calm; self.mood = mood
    }
}

/// What the owner's words mean for her face. Decided from the words by plain rules, never by the model.
public enum OrbMood: Sendable, Equatable {
    case none, thanks, praise, greeting, scold, hurry, goodbye

    /// How long the face holds, in seconds.
    var seconds: Double {
        switch self { case .none: 0; case .thanks, .praise: 4; case .greeting: 2.6; case .scold: 3.5; case .hurry: 1; case .goodbye: 3.2 }
    }

    public static func read(_ heard: String) -> OrbMood {
        let text = " " + heard.lowercased().map { $0.isLetter || $0 == "'" ? $0 : " " }.map(String.init).joined()
            .split(separator: " ").joined(separator: " ") + " "
        func has(_ phrases: [String]) -> Bool { phrases.contains { text.contains(" \($0) ") } }
        if has(["stupid", "idiot", "useless", "shut up", "dumb", "annoying", "i hate you", "that's wrong", "you're wrong", "you are wrong", "bad girl"]) { return .scold }
        if has(["hurry", "quickly", "urgent", "asap", "right now"]) { return .hurry }
        if has(["thank you", "thanks", "thankyou", "thank", "thx"]) { return .thanks }
        if has(["love you", "good job", "well done", "great job", "awesome", "amazing", "you're the best", "you are the best", "brilliant", "beautiful", "so smart", "perfect"]) { return .praise }
        if has(["bye", "goodbye", "good night", "see you", "see you later", "talk later", "good bye"]) { return .goodbye }
        if has(["hi", "hello", "hey", "hiya", "namaste", "good morning", "good evening", "good afternoon", "how are you"]) { return .greeting }
        return .none
    }
}

/// Where the eyes look when the mouse is near the orb.
public enum OrbGaze {
    /// `dx`, `dy`: the mouse relative to the orb's centre in points, y pointing down. nil beyond `radius`.
    public static func direction(dx: Double, dy: Double, radius: Double) -> CGVector? {
        let d = (dx * dx + dy * dy).squareRoot()
        guard radius > 0, d <= radius else { return nil }
        guard d > 0.5 else { return .zero }
        // Looks fully at the pointer from a short way off, and eases to the middle right on top of her.
        let strength = min(1, d / (radius * 0.25))
        return CGVector(dx: dx / d * strength, dy: dy / d * strength)
    }

    /// About 5 cm on this screen, in points, from its real size.
    public static func radius(pointsWide: Double, millimetresWide: Double, centimetres: Double = 5) -> Double {
        guard pointsWide > 0, millimetresWide > 0 else { return 250 }
        return pointsWide / (millimetresWide / 10) * centimetres
    }
}

/// A damped spring: it glides to its target and can overshoot a hair, the way something alive does.
struct Spring {
    var x: Double, v = 0.0
    init(_ x: Double) { self.x = x }
    mutating func step(to target: Double, w: Double, zeta: Double, dt: Double) {
        let n = max(1, Int((dt / 0.008).rounded(.up))), h = dt / Double(n)
        for _ in 0..<n {
            v += (w * w * (target - x) - 2 * zeta * w * v) * h
            x += v * h
        }
    }
}

private func smooth(_ x: Double) -> Double { let t = min(max(x, 0), 1); return t * t * (3 - 2 * t) }

/// Moves the orb's face smoothly from moment to moment: eyes glide, blink now and then, wink, glance about, and show
/// what she is doing. Call `step` once per drawn frame.
public final class OrbAnimator {
    private var rng: any RandomNumberGenerator
    private var last: Double?
    private var gx = Spring(0), gy = Spring(0), open = Spring(1), height = Spring(1), smile = Spring(0), tilt = Spring(0)
    private var aura = Spring(0.3), body = Spring(1), shakeAmp = Spring(0)
    private var anger = Spring(0), lift = Spring(0), blush = Spring(0), alert = Spring(0), dots = Spring(0), speakAmt = Spring(0)
    private var alertUntil = 0.0, moodUntil = 0.0, mood = OrbMood.none, lastMood = OrbMood.none
    private var levelS = 0.0
    private var previous = OrbActivity.idle
    private var nextBlink: Double?, blinkStart: Double?, nextWink: Double?, winkStart: Double?, winkRight = false
    private var nextGlance: Double?, glance = CGVector.zero, glanceUntil = 0.0, happyUntil = 0.0

    public init(rng: any RandomNumberGenerator = SystemRandomNumberGenerator()) { self.rng = rng }

    private func r(_ range: ClosedRange<Double>) -> Double { Double.random(in: range, using: &rng) }

    public func step(now: Double, _ input: OrbInput) -> OrbPose {
        let dt = min(max(now - (last ?? now - 1.0 / 60), 0), 0.1)
        last = now
        if nextBlink == nil { nextBlink = now + r(2...5); nextWink = now + r(10...20); nextGlance = now + r(1.5...4) }

        // Blinks: the lid closes quickly and opens a little slower, sometimes twice.
        if blinkStart == nil, let n = nextBlink, now >= n { blinkStart = now }
        var blink = 0.0
        if let s = blinkStart {
            let p = (now - s) / 0.21
            if p >= 1 { blinkStart = nil; nextBlink = now + (r(0...1) < 0.15 ? 0.15 : r(2.5...6)) }
            else { blink = p < 0.36 ? smooth(p / 0.36) : 1 - smooth((p - 0.36) / 0.64) }
        }
        // A wink with one eye, only when she is idle.
        var wink = 0.0
        if winkStart == nil, let n = nextWink, now >= n {
            if input.activity == .idle && !input.calm { winkStart = now; winkRight = r(0...1) < 0.5 } else { nextWink = now + r(10...20) }
        }
        if let s = winkStart {
            let p = (now - s) / 0.7
            if p >= 1 { winkStart = nil; nextWink = now + r(12...25) }
            else { wink = p < 0.22 ? smooth(p / 0.22) : p < 0.55 ? 1 : 1 - smooth((p - 0.55) / 0.45) }
        }
        // Looking about on her own when the mouse is not near: left, right, up, down.
        if let n = nextGlance, now >= n {
            if !input.calm && input.activity == .idle {
                glance = CGVector(dx: r(-0.9...0.9), dy: r(-0.6...0.55)); glanceUntil = now + r(0.9...2.2)
            }
            nextGlance = now + r(2...5.5)
        }
        if now > glanceUntil { glance = .zero }
        if previous == .thinking && input.activity == .speaking { happyUntil = now + 0.8 }
        // She wakes: eyes wide, a quick shake, "!" ticks.
        if previous == .idle && input.activity == .listening { alertUntil = now + 0.9 }
        // What the owner's words meant: the face answers for a few seconds.
        if input.mood != .none && input.mood != lastMood {
            mood = input.mood; moodUntil = now + input.mood.seconds
            if mood == .hurry { alertUntil = now + 0.9 }
        }
        lastMood = input.mood
        previous = input.activity
        let alerting = now < alertUntil
        let felt = now < moodUntil ? mood : OrbMood.none
        let thanked = felt == .thanks || felt == .praise

        // The voice level, eased: quick to rise, slow to fall, so nothing flickers.
        let raw = min(max(input.level, 0), 1)
        levelS += (raw - levelS) * (1 - exp(-(raw > levelS ? 12 : 4) * dt))
        let lvl = levelS

        var gaze = input.pointer ?? glance
        var an = 0.0, lf = 0.0
        var o = 1.0, h = 1.0, sm = 0.0, tl = 0.0, au = 0.3, bd = 1 + 0.02 * sin(now * 1.3)
        switch input.activity {
        case .idle: break
        case .listening:
            o = 1.12; au = 0.35 + min(lvl * 4, 0.6); bd = 1 + min(lvl * 3, 0.08)
            // While you talk she looks straight at you (owner, 2026-12-11).
            gaze = .zero
        case .thinking:
            o = 0.82; lf = 0.3; au = 0.6 + 0.1 * sin(now * 1.8)
            if input.pointer == nil { gaze = CGVector(dx: sin(now * 0.9) * 0.6, dy: -0.45 + 0.1 * sin(now * 1.7)) }
        case .speaking:
            // Slow, overlapping swells in place of a fast pulse.
            let m = (0.5 + 0.5 * sin(now * 3.1)) * (0.65 + 0.35 * sin(now * 5.3 + 1))
            h = 1 + 0.07 * m + 0.12 * lvl; au = 0.5 + 0.12 * m; bd = 1 + 0.012 * m
            // While she talks she looks straight at you too.
            gaze = .zero
        case .error:
            o = 0.18; tl = -0.4; an = 1; au = 0.7
        }
        if input.waiting && input.activity != .error { tl = 0.18; lf = 0.7; o = max(o, 1.05); if input.pointer == nil { gaze.dy = min(gaze.dy, -0.15) } }
        if now < happyUntil || thanked || felt == .greeting || felt == .goodbye { sm = 1 }
        if felt == .goodbye { o = min(o, 0.7) }
        if felt == .scold && input.activity != .error { tl = 0.3; o = 0.6; au = 0.15 }
        if alerting && input.activity != .error { o = 1.35; lf = 1; tl = 0 }
        sm = min(1, sm + 0.45 * wink)
        if sm > 0.3 { h = 1 }

        gx.step(to: gaze.dx, w: 10, zeta: 0.8, dt: dt); gy.step(to: gaze.dy, w: 10, zeta: 0.8, dt: dt)
        open.step(to: o, w: 16, zeta: 1, dt: dt); height.step(to: h, w: 12, zeta: 1, dt: dt)
        smile.step(to: sm, w: 9, zeta: 1, dt: dt); tilt.step(to: tl, w: 8, zeta: 1, dt: dt)
        aura.step(to: au, w: 4, zeta: 1, dt: dt); body.step(to: bd, w: 9, zeta: 1, dt: dt)
        let shaking = (input.activity == .error || (alerting && alertUntil - now > 0.35)) && !input.calm
        shakeAmp.step(to: shaking ? 1 : 0, w: 12, zeta: 1, dt: dt)
        anger.step(to: an, w: 10, zeta: 1, dt: dt); lift.step(to: lf, w: 12, zeta: 0.9, dt: dt)
        blush.step(to: thanked ? 1 : 0, w: 5, zeta: 1, dt: dt); alert.step(to: alerting ? 1 : 0, w: 14, zeta: 1, dt: dt)
        let busy = input.activity == .speaking || input.activity == .thinking
        dots.step(to: busy ? 1 : 0, w: 7, zeta: 1, dt: dt); speakAmt.step(to: input.activity == .speaking ? 1 : 0, w: 8, zeta: 1, dt: dt)

        var out = OrbPose()
        out.gaze = CGVector(dx: min(max(gx.x, -1.05), 1.05), dy: min(max(gy.x, -1.05), 1.05))
        out.openL = max(0, open.x * (1 - blink) * (winkRight ? 1 : 1 - wink))
        out.openR = max(0, open.x * (1 - blink) * (winkRight ? 1 - wink : 1))
        out.height = height.x; out.smile = min(max(smile.x, 0), 1); out.tilt = tilt.x
        out.aura = min(max(aura.x, 0), 1); out.bodyScale = body.x
        out.anger = min(max(anger.x, 0), 1); out.lift = min(max(lift.x, 0), 1)
        out.blush = min(max(blush.x, 0), 1); out.alert = min(max(alert.x, 0), 1)
        out.dots = min(max(dots.x, 0), 1); out.speak = min(max(speakAmt.x, 0), 1); out.energy = min(max(lvl, 0), 1)
        out.shake = CGVector(dx: sin(now * 38) * 0.018 * shakeAmp.x, dy: sin(now * 31 + 1) * 0.012 * shakeAmp.x)
        return out
    }
}
