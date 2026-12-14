import AppKit
import Combine
import SwiftUI
import AlmostHumanCore
import AlmostHumanMac

/// What decides between the notch and the orb besides her own state: the board, a card, and a click on the pill.
@MainActor
final class PresenceModel: ObservableObject {
    @Published var boardUp = false
    @Published var cardUp = false
    /// The owner clicked the pill: the orb stays down until she goes back to sleep.
    @Published var pinned = false
}

/// The pill that grows out of the notch: her eyes on the left, her voice on the right, and what she hears or says in a
/// small card underneath.
struct NotchView: View {
    @ObservedObject var assistant: TurnCoordinator
    @ObservedObject var shape: NotchShapeModel
    var tap: () -> Void

    /// Room on each side of the notch for the eyes and the voice line.
    static let side: CGFloat = 64
    static let cardWidth: CGFloat = 360

    var body: some View {
        VStack(spacing: 6) {
            pill
            if shape.open, shape.showWords, let line {
                Text(line)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(3)
                    .truncationMode(.head)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .frame(maxWidth: Self.cardWidth)
                    .background(.black, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .shadow(color: .black.opacity(0.7), radius: 10, y: 3)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .frame(width: shape.panelWidth, height: shape.panelHeight, alignment: .top)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: shape.open)
        .animation(.easeOut(duration: 0.2), value: line)
    }

    /// Her own state, or speaking while she says something on her own.
    private var state: AssistantState { shape.alone != nil && assistant.state == .hidden ? .speaking : assistant.state }

    private var pill: some View {
        let w = shape.open ? shape.notch + Self.side * 2 : max(shape.notch, 1)
        return HStack(spacing: 0) {
            NotchEyes(state: state, level: assistant.level).frame(width: Self.side)
            Spacer(minLength: shape.notch)
            NotchVoice(state: state, level: assistant.level).opacity(state == .listening && !assistant.micReady ? 0.3 : 1).frame(width: Self.side)
        }
        .opacity(shape.open ? 1 : 0)
        .frame(width: w, height: shape.height)
        .background(NotchPill().fill(.black).shadow(color: .black.opacity(shape.open ? 0.7 : 0), radius: 10, y: 3))
        .contentShape(Rectangle())
        .onTapGesture(perform: tap)
    }

    /// What she heard while listening and thinking, then what she says.
    private var line: String? {
        let words: String
        switch assistant.state {
        case .listening, .thinking: words = assistant.heard
        case .speaking: words = assistant.reply
        case .hidden: words = shape.alone ?? ""
        default: words = ""
        }
        let t = words.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}

/// Square top (it joins the screen's edge and the notch), round bottom corners.
struct NotchPill: Shape {
    func path(in r: CGRect) -> Path {
        let c = min(14, r.height / 2)
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - c))
        p.addQuadCurve(to: CGPoint(x: r.maxX - c, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + c, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - c), control: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// Her two eyes, small. The same face engine as the orb, so they move the same way: blinks that ease shut and open,
/// slow glances when she is idle, a thoughtful look up while she thinks, and straight at you while either of you talks.
struct NotchEyes: View {
    let state: AssistantState
    var level: Float = 0
    @State private var animator = OrbAnimator()
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let pose = animator.step(now: t, OrbInput(activity: activity, level: Double(level), calm: calm))
            HStack(spacing: 5) {
                eye(pose.openL * pose.height)
                eye(pose.openR * pose.height)
            }
            .offset(x: pose.gaze.dx * 3, y: pose.gaze.dy * 2)
        }
    }

    private func eye(_ open: Double) -> some View {
        Capsule().fill(.white)
            .frame(width: 6, height: max(1.5, 13 * min(open, 1.2)))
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
}

/// A short voice line: it moves with her voice when she talks and with yours when she listens; three soft dots while
/// she thinks; flat when she is quiet.
struct NotchVoice: View {
    let state: AssistantState
    let level: Float
    /// The voice level, eased: quick to rise, slow to fall, so the line never jitters.
    private final class Eased { var v = 0.0, last: Double? }
    @State private var eased = Eased()

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let _ = ease(t)
            HStack(spacing: 3) {
                ForEach(0..<5, id: \.self) { i in
                    Capsule().fill(.white)
                        .frame(width: 3, height: height(i, t))
                }
            }
        }
    }

    private func ease(_ t: Double) {
        let dt = min(max(t - (eased.last ?? t), 0), 0.1)
        eased.last = t
        let raw = min(max(Double(level) * 3, 0), 1)
        eased.v += (raw - eased.v) * (1 - exp(-(raw > eased.v ? 14 : 5) * dt))
    }

    private func height(_ i: Int, _ t: Double) -> CGFloat {
        let wave = 0.5 + 0.5 * sin(t * 5.5 + Double(i) * 1.1)
        switch state {
        case .speaking, .listening:
            let l = max(0.18, eased.v)
            return CGFloat(3 + 13 * l * (0.45 + 0.55 * wave))
        case .thinking:
            return CGFloat(3 + 4 * (0.5 + 0.5 * sin(t * 3 - Double(i) * 0.8)))
        default:
            return 3
        }
    }
}

/// The size of the notch on this screen, and whether the pill is out.
@MainActor
final class NotchShapeModel: ObservableObject {
    @Published var open = false
    /// The owner's switch: show what was heard and what she says under the notch.
    @Published var showWords = true
    /// What she is saying on her own (the evening reminder, a job's result) while nobody opened her; nil otherwise.
    @Published var alone: String?
    @Published private(set) var notch: CGFloat = 0
    @Published private(set) var height: CGFloat = 32

    var panelWidth: CGFloat { max(notch + NotchView.side * 2, NotchView.cardWidth) + 24 }
    var panelHeight: CGFloat { height + 110 }

    /// The screen with a notch (the MacBook's own), or the main screen with the pill under its menu bar's middle.
    func measure() -> NSScreen? {
        guard let s = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main ?? NSScreen.screens.first else { return nil }
        if s.safeAreaInsets.top > 0, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
            notch = max(0, s.frame.width - l.width - r.width)
            height = s.safeAreaInsets.top
        } else {
            notch = 0
            height = max(24, s.frame.maxY - s.visibleFrame.maxY)
        }
        return s
    }
}

/// The window the pill lives in: above the menu bar, on every Space, never in screenshots, never takes the keyboard.
final class NotchPanel: NSPanel {
    let shape = NotchShapeModel()
    private var closing: DispatchWorkItem?
    /// The last call was grow, not shrink.
    private var wanted = false

    init(assistant: TurnCoordinator, tap: @escaping () -> Void) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 400, height: 150),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        collectionBehavior = Panels.pinned
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        sharingType = .none
        hidesOnDeactivate = false
        contentView = NSHostingView(rootView: NotchView(assistant: assistant, shape: shape, tap: tap))
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    /// It sits over the menu bar on purpose: don't let AppKit push it below.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// Meant to be showing, but the window server has it nowhere.
    var isLost: Bool { wanted && !Panels.isOnScreen(self) }

    /// Grows out of the notch.
    func grow() {
        wanted = true
        closing?.cancel(); closing = nil
        if !isVisible {
            guard let s = shape.measure() else { return }
            let w = shape.panelWidth, h = shape.panelHeight
            setFrame(NSRect(x: s.frame.midX - w / 2, y: s.frame.maxY - h, width: w, height: h), display: true)
            orderFrontRegardless()
        }
        // A step later, so it animates out; not if she was put away in between (a quick off and on).
        if !shape.open { DispatchQueue.main.async { if self.wanted { self.shape.open = true } } }
    }

    /// Shrinks back into the notch, then goes.
    func shrink() {
        wanted = false
        guard isVisible, closing == nil else { if !isVisible { shape.open = false }; return }
        shape.open = false
        let work = DispatchWorkItem { [weak self] in self?.orderOut(nil); self?.closing = nil }
        closing = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }
}
