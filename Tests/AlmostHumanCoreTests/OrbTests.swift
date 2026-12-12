import Foundation
import Testing
@testable import AlmostHumanCore

private struct Seeded: RandomNumberGenerator {
    var s: UInt64
    mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) }
}

private func run(_ seconds: Double, _ input: OrbInput, seed: UInt64 = 7, each: (OrbPose) -> Void = { _ in }) -> OrbPose {
    let a = OrbAnimator(rng: Seeded(s: seed))
    var pose = OrbPose(), t = 100.0
    while t < 100 + seconds { pose = a.step(now: t, input); each(pose); t += 1.0 / 60 }
    return pose
}

@Test func eyesFollowTheMouseOnlyWhenItIsNear() {
    #expect(OrbGaze.direction(dx: 400, dy: 0, radius: 250) == nil)
    let right = OrbGaze.direction(dx: 100, dy: 0, radius: 250)!
    #expect(right.dx > 0.9 && abs(right.dy) < 0.01)
    let above = OrbGaze.direction(dx: 0, dy: -100, radius: 250)!     // y points down: above is negative
    #expect(above.dy < -0.9)
    #expect(OrbGaze.direction(dx: 0, dy: 0, radius: 250) == .zero)
    for d in stride(from: 1.0, through: 250, by: 7) {
        let g = OrbGaze.direction(dx: d * 0.6, dy: d * 0.8, radius: 250)!
        #expect((g.dx * g.dx + g.dy * g.dy).squareRoot() <= 1.0001)
    }
}

@Test func fiveCentimetresComesFromTheRealScreenSize() {
    // A 14-inch MacBook: about 302 mm wide and 1512 points.
    let r = OrbGaze.radius(pointsWide: 1512, millimetresWide: 302)
    #expect(r > 240 && r < 260)
    #expect(OrbGaze.radius(pointsWide: 0, millimetresWide: 0) == 250)
}

@Test func theFaceMatchesWhatSheIsDoing() {
    let think = run(2, OrbInput(activity: .thinking))
    #expect(think.gaze.dy < -0.3 && think.openL < 0.9)
    let listen = run(2, OrbInput(activity: .listening, level: 0.3))
    #expect(listen.aura > 0.8 && listen.bodyScale > 1.05)
    let bad = run(2, OrbInput(activity: .error))
    #expect(bad.tilt < -0.3 && bad.openL < 0.8)   // cross now, not sad
    let near = run(2, OrbInput(activity: .idle, pointer: CGVector(dx: 1, dy: 0)))
    #expect(near.gaze.dx > 0.9)
    let asking = run(2, OrbInput(activity: .idle, waiting: true))
    #expect(asking.tilt > 0.1)
}

@Test func shesTremblesWhenSomethingWentWrongButNotWithReduceMotion() {
    var shook = false
    _ = run(2, OrbInput(activity: .error)) { if $0.shake != .zero { shook = true } }
    #expect(shook)
    var calmShook = false
    _ = run(2, OrbInput(activity: .error, calm: true)) { if $0.shake != .zero { calmShook = true } }
    #expect(!calmShook)
}

@Test func sheBlinksAndWinksWhenIdleAndNeverBeyondRange() {
    var blinked = false, winked = false, bad = false
    _ = run(60, OrbInput(activity: .idle)) { p in
        if p.openL < 0.2 && p.openR < 0.2 { blinked = true }
        if abs(p.openL - p.openR) > 0.5 { winked = true }
        if ![p.openL, p.openR, p.height, p.smile, p.tilt, p.aura, p.bodyScale, p.gaze.dx, p.gaze.dy].allSatisfy(\.isFinite) || p.openL < 0 || p.openL > 1.4 { bad = true }
    }
    #expect(blinked && winked && !bad)
    var calmWink = false
    _ = run(120, OrbInput(activity: .idle, calm: true)) { if abs($0.openL - $0.openR) > 0.05 { calmWink = true } }
    #expect(!calmWink)
}

@Test func aLongPauseBetweenFramesDoesNotJump() {
    let a = OrbAnimator(rng: Seeded(s: 1))
    _ = a.step(now: 0, OrbInput(activity: .idle))
    let p = a.step(now: 50, OrbInput(activity: .idle, pointer: CGVector(dx: 1, dy: 0)))
    #expect(p.gaze.dx < 0.7)
}

@Test func talkingNeverFlickersEvenWithJumpyVolume() {
    // A noisy voice level must not make the slow parts jump from one frame to the next.
    let a = OrbAnimator(rng: Seeded(s: 3))
    var noise = Seeded(s: 99)
    var prev = OrbPose(), t = 100.0, worst = 0.0, first = true
    while t < 106 {
        let level = Double(noise.next() % 1000) / 1000
        let p = a.step(now: t, OrbInput(activity: .speaking, level: level))
        if !first && t > 101 {
            worst = max(worst, abs(p.height - prev.height), abs(p.aura - prev.aura), abs(p.bodyScale - prev.bodyScale),
                        abs(p.gaze.dx - prev.gaze.dx), abs(p.gaze.dy - prev.gaze.dy))
        }
        #expect(p.height.isFinite && p.aura.isFinite && p.bodyScale.isFinite && p.gaze.dx.isFinite)
        prev = p; first = false; t += 1.0 / 60
    }
    #expect(worst < 0.05)
}

@Test func eyesMoveSmoothlyWhenTheMouseJumps() {
    let a = OrbAnimator(rng: Seeded(s: 5))
    var prev = OrbPose(), t = 100.0, worst = 0.0
    for i in 0..<240 {
        let ptr = i < 120 ? CGVector(dx: -1, dy: 0) : CGVector(dx: 1, dy: 0)
        let p = a.step(now: t, OrbInput(activity: .idle, pointer: ptr))
        if i > 30 { worst = max(worst, abs(p.gaze.dx - prev.gaze.dx)) }
        prev = p; t += 1.0 / 60
    }
    #expect(worst < 0.15)   // a full left-to-right swing takes about a third of a second
    #expect(prev.gaze.dx > 0.9)
}

@Test func sheWakesWithAShakeAndTicksThenSettles() {
    let a = OrbAnimator(rng: Seeded(s: 11))
    var t = 100.0, shook = false, ticks = 0.0, last = OrbPose()
    for _ in 0..<180 {
        last = a.step(now: t, OrbInput(activity: .listening))
        if last.shake != .zero { shook = true }
        ticks = max(ticks, last.alert); t += 1.0 / 60
    }
    #expect(shook && ticks > 0.9)
    #expect(last.alert < 0.01 && abs(last.shake.dx) < 0.001)
    // Reduce Motion: no shake.
    let b = OrbAnimator(rng: Seeded(s: 11)); var still = true; t = 100
    for _ in 0..<120 { if b.step(now: t, OrbInput(activity: .listening, calm: true)).shake != .zero { still = false }; t += 1.0 / 60 }
    #expect(still)
}

@Test func herFaceAnswersWhatSheIsTold() {
    #expect(OrbMood.read("Thank you Almost Human") == .thanks && OrbMood.read("thanks!") == .thanks)
    #expect(OrbMood.read("hey Almost Human how are you") == .greeting && OrbMood.read("Hello") == .greeting)
    #expect(OrbMood.read("you're so smart, good job") == .praise)
    #expect(OrbMood.read("you are useless") == .scold && OrbMood.read("hurry up") == .hurry)
    #expect(OrbMood.read("good night") == .goodbye)
    #expect(OrbMood.read("what is the weather") == .none && OrbMood.read("what is thinking") == .none)
    #expect(OrbMood.read("this is the shiny one") == .none)   // "hi" inside a word is not a greeting
    let a = OrbAnimator(rng: Seeded(s: 2))
    var t = 100.0, peak = OrbPose(), last = OrbPose()
    for _ in 0..<600 {
        last = a.step(now: t, OrbInput(activity: .speaking, mood: .thanks))
        if last.blush > peak.blush { peak = last }
        t += 1.0 / 60
    }
    #expect(peak.blush > 0.9 && peak.smile > 0.9)
    #expect(last.blush < 0.05)
    let sorry = run(2, OrbInput(activity: .speaking, mood: .scold))
    #expect(sorry.tilt > 0.2 && sorry.openL < 0.8 && sorry.blush < 0.01)
    let hi = run(1.5, OrbInput(activity: .idle, mood: .greeting))
    #expect(hi.smile > 0.8 && hi.blush < 0.01)
}

@Test func errorLooksCrossAndAskingRaisesTheBrows() {
    let cross = run(2, OrbInput(activity: .error))
    #expect(cross.anger > 0.9 && cross.openL < 0.3 && cross.tilt < -0.3)
    let asking = run(2, OrbInput(activity: .idle, waiting: true))
    #expect(asking.lift > 0.5 && asking.anger < 0.01)
    #expect(run(2, OrbInput(activity: .idle)).anger < 0.01)
}

@Test func theLittleDotsGatherIntoARowWhileSheSpeaksOrThinks() {
    let idle = run(2, OrbInput(activity: .idle))
    #expect(idle.dots < 0.01)
    let talking = run(2, OrbInput(activity: .speaking, level: 0.6))
    #expect(talking.dots > 0.95 && talking.speak > 0.9)
    let thinking = run(2, OrbInput(activity: .thinking))
    #expect(thinking.dots > 0.95 && thinking.speak < 0.1)
}

@Test func sheLooksStraightAtYouWhileYouTalkAndWhileSheTalks() {
    // The owner: "when I speak, it should see us directly". No glancing about, no following the mouse, no swaying.
    for activity in [OrbActivity.listening, .speaking] {
        var worst = 0.0
        _ = run(12, OrbInput(activity: activity, level: 0.3, pointer: CGVector(dx: 0.9, dy: 0.5))) { p in
            worst = max(worst, abs(p.gaze.dx), abs(p.gaze.dy))
        }
        #expect(worst < 0.02, "\(activity) gaze strayed by \(worst)")
    }
}

@Test func herBlinkIsSmoothNotASnap() {
    // Between two frames the eye never jumps more than a third of the way shut.
    var prev: Double?, jump = 0.0
    _ = run(20, OrbInput(activity: .idle)) { p in
        if let q = prev { jump = max(jump, abs(p.openL - q)) }
        prev = p.openL
    }
    #expect(jump < 0.34)
}
