import AppKit
import ImageIO
import SwiftUI
import AlmostHumanCore
import AlmostHumanMac

/// Almost Human's drawing board: a large slate in the middle of the screen where she draws while she explains.
/// Drawings made together in one answer are pages of one lesson: the board shows the first, and turns to the next
/// when her voice reaches it. It stays after she stops talking, until it's closed or a new answer brings new drawings;
/// it never takes the keyboard.
@MainActor
final class SketchBoard: SketchShower {
    /// The clip her voice is playing now, so the board draws and captions in step with it.
    var clip: @Sendable () async -> SpokenClip? = { nil }
    /// Makes a drawing of something the picture library has no proper drawing of. nil: no image model.
    var pictures: BoardPictures?
    /// Writes what the board did to her activity log (never the words).
    var note: @MainActor (String) -> Void = { _ in }
    /// Tells whether the board is up, so the orb comes down for it.
    var shown: @MainActor (Bool) -> Void = { _ in }
    private var panel: OverlayPanel?
    private var follow: Task<Void, Never>?
    private var pages: [(sketch: Sketch, plan: SketchPlan)] = []
    private var page = 0
    private var live = BoardLive()
    /// Her voice has started on this lesson: a drawing after that starts a new lesson.
    private var spoken = false

    nonisolated func show(_ sketch: Sketch) async -> Bool { await put(sketch) }
    nonisolated func close() async { await MainActor.run { self.hide() } }

    private func put(_ sketch: Sketch) -> Bool {
        let plan = SketchLayout.plan(sketch)
        if panel != nil, !spoken, !pages.isEmpty {
            // Another drawing for the same answer: the next page.
            pages.append((sketch, plan))
            live.pageLabel = "1 of \(pages.count)"
            note("board page \(pages.count) queued (\(sketch.kind.rawValue))")
            return true
        }
        hide()
        pages = [(sketch, plan)]
        spoken = false
        guard present(0) else { pages = []; return false }
        note("board shown (\(sketch.kind.rawValue))")
        startFollowing()
        return true
    }

    /// Puts page `i` up, in place of whatever was there.
    private func present(_ i: Int) -> Bool {
        let (sketch, plan) = pages[i]
        let mouse = NSEvent.mouseLocation
        guard let screen = (NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main)?.visibleFrame else { return false }
        let fresh = BoardLive()
        fresh.pageLabel = pages.count > 1 ? "\(i + 1) of \(pages.count)" : ""
        fresh.speechStart = i > 0 ? Date() : nil
        // Big enough to read across a room: about 60% of the screen's width, never so tall it doesn't fit.
        let scale = max(1, min(1.45, screen.width * 0.6 / plan.size.width, (screen.height * 0.82 - 190) / plan.size.height))
        let p = OverlayPanel(content: SketchBoardView(sketch: sketch, plan: plan, style: InkStyle.standard, live: fresh, scale: scale) { [weak self] in self?.hide() })
        guard let size = p.contentView?.fittingSize, size.width > 0, size.height > 0, size.height <= screen.height - 16 else {
            note("board page \(i + 1) too big for the screen")
            return false
        }
        p.becomesKeyOnlyIfNeeded = true
        // Unlike her other windows, the board can be captured: it holds a lesson, not her private chat, and the owner
        // may want to record or share it.
        p.sharingType = .readOnly
        let x = screen.midX - size.width / 2
        let y = min(screen.maxY - size.height - 24, max(screen.minY + 24, screen.midY - size.height / 2 + 40))
        p.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        p.orderFrontRegardless()
        panel?.orderOut(nil)
        panel = p
        shown(true)
        page = i
        live = fresh
        fetchDrawings(plan, into: fresh)
        return true
    }

    /// Asks the image model for each drawing this page wants; each fades in when it comes. Never holds the page up.
    private func fetchDrawings(_ plan: SketchPlan, into live: BoardLive) {
        guard let pictures else { return }
        var wanted: [String] = []
        for m in plan.marks { if case .drawing(let what, _) = m.shape, !wanted.contains(what) { wanted.append(what) } }
        for what in wanted {
            Task { [weak self, weak live] in
                let started = Date()
                let out = await pictures.picture(of: what)
                guard let live else { return }
                switch out {
                case .picture(let data):
                    guard let src = CGImageSourceCreateWithData(data as CFData, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
                        self?.note("board picture unreadable"); return
                    }
                    live.pictureAt[what] = Date()
                    live.pictures[what] = img
                    self?.note(String(format: "board picture drawn in %.1f s", Date().timeIntervalSince(started)))
                case .none(let why):
                    self?.note("board picture not made: \(why)")
                }
            }
        }
    }

    private func startFollowing() {
        follow?.cancel()
        let clip = self.clip
        follow = Task { @MainActor [weak self] in
            var quiet = 0, pageSince = Date(), lastPart = -1
            while !Task.isCancelled, let self, self.panel != nil {
                if let c = await clip() {
                    quiet = 0
                    if !self.spoken { self.spoken = true; pageSince = Date(); self.note("board following the voice") }
                    if self.live.speechStart == nil { self.live.speechStart = c.start }
                    let f = c.seconds > 0 ? Date().timeIntervalSince(c.start) / c.seconds : 0
                    let sentence = BoardSync.sentence(in: c.text, at: f)
                    // Words from another page (she may take the drawings in any order): turn to it.
                    if BoardSync.part(for: sentence, says: self.pages[self.page].plan.says) == nil,
                       let k = self.pages.indices.first(where: { $0 != self.page && BoardSync.part(for: sentence, says: self.pages[$0].plan.says) != nil }) {
                        if self.present(k) { self.note("board turned to page \(k + 1)"); pageSince = Date(); lastPart = -1 }
                    }
                    if sentence != self.live.caption { self.live.caption = sentence }
                    let says = self.pages[self.page].plan.says
                    if let part = BoardSync.part(for: sentence, says: says, from: self.live.step ?? 0), part != self.live.step {
                        self.live.reach(part)
                        if part != lastPart { lastPart = part; self.note("board drew page \(self.page + 1) part \(part + 1) as it was said") }
                    } else if self.live.step == nil, self.page + 1 < self.pages.count,
                              Date().timeIntervalSince(pageSince) > SketchPacing(says: says).total + 2 {
                        // Her words never matched this page: turn when it should be done.
                        if self.present(self.page + 1) { self.note("board turned to page \(self.page + 1) by time"); pageSince = Date() }
                    }
                } else if self.spoken {
                    quiet += 1
                    if quiet == 20, !self.live.caption.isEmpty { self.live.caption = "" }
                }
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }

    func hide() {
        follow?.cancel()
        follow = nil
        panel?.orderOut(nil)
        panel = nil
        shown(false)
    }
}

/// What the board knows of her voice: when she started, which part she is on, and the words she is saying.
@MainActor
final class BoardLive: ObservableObject {
    @Published var caption = ""
    @Published var pageLabel = ""
    @Published private(set) var step: Int?
    /// Drawings from the image model, by what they show, and when each came (for its fade).
    @Published var pictures: [String: CGImage] = [:]
    var pictureAt: [String: Date] = [:]
    var speechStart: Date?
    private(set) var reachedAt: [Int: Date] = [:]

    func reach(_ part: Int) {
        let now = Date()
        // Parts she skipped over finish drawing at once.
        for i in 0..<part where reachedAt[i] == nil { reachedAt[i] = now.addingTimeInterval(-2) }
        reachedAt[part] = now
        step = part
    }
}

struct SketchBoardView: View {
    let sketch: Sketch
    let plan: SketchPlan
    let style: InkStyle
    @ObservedObject var live: BoardLive
    var scale: CGFloat = 1
    var close: () -> Void

    @State private var start = Date()
    @State private var shown = false
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var calm
    private var pacing: SketchPacing { SketchPacing(says: plan.says) }
    // A clean white board (owner, 2026-12-15): dark pencil, one deep ink colour for what she is talking about, no glow.
    private let graphite = Color(white: 0.17)
    private let accent = Color(red: 0.31, green: 0.27, blue: 0.76)
    private let paper = Color(white: 0.995)

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: calm)) { tl in
            let t = calm ? 999 : tl.date.timeIntervalSince(start)
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: sketch.title).font(.system(size: 22 * min(scale, 1.2), weight: .semibold)).foregroundStyle(Color(white: 0.1))
                    Spacer(minLength: 16)
                    if !live.pageLabel.isEmpty {
                        Text(verbatim: live.pageLabel).font(.system(size: 12, weight: .medium)).foregroundStyle(Color(white: 0.5))
                    }
                    // Only there when the mouse is over the board, so nothing pokes out.
                    Button(action: close) {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(white: 0.4))
                            .frame(width: 24, height: 24).background(Circle().fill(Color.black.opacity(0.05)))
                    }
                    .buttonStyle(.plain)
                    .opacity(hovering ? 1 : 0.25)
                    .accessibilityLabel("Close")
                }
                Canvas { ctx, _ in
                    ctx.scaleBy(x: scale, y: scale)
                    draw(&ctx, t)
                }
                .frame(width: plan.size.width * scale, height: plan.size.height * scale)
                // Her words, as she says them.
                Text(verbatim: live.caption)
                    .font(.system(size: 16 * min(scale, 1.25), weight: .regular))
                    .foregroundStyle(Color(white: 0.25))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .frame(width: plan.size.width * scale, height: 62 * min(scale, 1.25))
                    .id(live.caption)
                    .transition(.opacity)
                    .animation(.easeOut(duration: 0.25), value: live.caption)
            }
            .padding(EdgeInsets(top: 22, leading: 28, bottom: 18, trailing: 22))
            .background {
                let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
                shape.fill(paper)
                    .overlay(shape.stroke(Color.black.opacity(0.06), lineWidth: 1))
                    .shadow(color: .black.opacity(0.16), radius: 28, y: 10)
            }
            // Room for the soft shadow inside the window.
            .padding(36)
            .environment(\.colorScheme, .light)
            .onHover { hovering = $0 }
        }
        .fixedSize()
        .opacity(shown ? 1 : 0)
        .scaleEffect(shown ? 1 : 0.985)
        .onAppear {
            start = Date()
            withAnimation(.easeOut(duration: 0.3)) { shown = true }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: sketch.title))
    }

    private func font(_ s: SketchMark.Style) -> Font {
        switch s {
        case .label: .system(size: 14, weight: .medium, design: .rounded)
        case .heading: .system(size: 16, weight: .semibold)
        case .note: .system(size: 12, weight: .regular, design: .rounded)
        case .small: .system(size: 11, weight: .medium, design: .rounded)
        case .mono: .system(size: 13, weight: .regular, design: .monospaced)
        case .dim: .system(size: 11, weight: .regular, design: .monospaced)
        }
    }

    /// How far step `i` has drawn: in step with her voice when her words match the drawing; by an estimate of her pace
    /// when they don't (3 s after she starts with no match); the first step draws at once, while she gets ready.
    private func progress(_ i: Int, _ t: TimeInterval) -> Double {
        if calm { return 1 }
        let now = Date()
        if let at = live.reachedAt[i] { return min(1, max(0, now.timeIntervalSince(at) / 1.1)) }
        if i == 0 { return min(1, max(0, t / 1.1)) }
        if live.step == nil, let s = live.speechStart, now.timeIntervalSince(s) > 3 {
            return pacing.progress(i, at: now.timeIntervalSince(s) + SketchPacing.lead)
        }
        return 0
    }

    private func spoken(_ t: TimeInterval) -> Int? {
        if calm { return nil }
        if let s = live.step { return live.caption.isEmpty ? nil : s }
        if let s = live.speechStart { return pacing.speaking(at: Date().timeIntervalSince(s) + SketchPacing.lead) }
        return nil
    }

    private func draw(_ ctx: inout GraphicsContext, _ t: TimeInterval) {
        let speaking = spoken(t)
        var monoLine = 0
        let monoCount = plan.marks.filter { if case .text(_, _, .mono, _) = $0.shape { return true }; return false }.count
        // Highlighter swipes go under everything, growing left to right.
        for m in plan.marks {
            guard case .wash(let r) = m.shape else { continue }
            let p = inkEase(progress(m.step, t))
            guard p > 0 else { continue }
            ctx.fill(Path(roundedRect: CGRect(x: r.minX, y: r.minY, width: r.width * p, height: r.height), cornerRadius: 5),
                     with: .color(accent.opacity(speaking == m.step ? 0.16 : 0.08)))
        }
        for (i, m) in plan.marks.enumerated() {
            let p = progress(m.step, t)
            let isMono: Bool = { if case .text(_, _, .mono, _) = m.shape { return true }; return false }()
            defer { if isMono { monoLine += 1 } }
            guard p > 0 else { continue }
            let lit = m.accent || speaking == m.step
            let color = lit ? accent : graphite
            let seed = i &* 7 &+ 3
            switch m.shape {
            case .wash: continue
            case .drawing(let what, let r):
                // The image model's drawing, once it has come: over the stand-in, fading in (BoardPictures).
                guard let img = live.pictures[what], let came = live.pictureAt[what] else { continue }
                let fade = min(1, max(0, Date().timeIntervalSince(came) / 0.6)) * min(1, p * 1.4)
                guard fade > 0 else { continue }
                ctx.fill(Path(r.insetBy(dx: -4, dy: -4)), with: .color(paper.opacity(fade)))
                var c = ctx
                c.opacity = fade
                c.blendMode = .multiply
                c.draw(Image(decorative: img, scale: 1), in: r.insetBy(dx: -r.width * 0.12, dy: -r.height * 0.12))
                continue
            case .text(let words, let r, let s, let centered):
                var shown = words
                var alpha = min(1, max(0, (p - 0.25) / 0.6))
                if isMono {
                    // Code types itself out, line after line.
                    let f = min(1, max(0, p * Double(monoCount) - Double(monoLine)))
                    shown = String(words.prefix(Int((Double(words.count) * f).rounded(.up))))
                    alpha = f > 0 ? 1 : 0
                }
                guard alpha > 0, !shown.isEmpty else { continue }
                let tint: Color = switch s {
                case .note, .small: Color(white: 0.4)
                case .dim: Color(white: 0.62)
                default: lit && (m.accent || s == .heading) ? accent : Color(white: 0.12)
                }
                let text = ctx.resolve(Text(verbatim: shown).font(font(s)).foregroundColor(tint))
                let fit = text.measure(in: CGSize(width: r.width, height: .greatestFiniteMagnitude))
                let box = CGRect(x: centered ? r.midX - fit.width / 2 : r.minX, y: centered ? r.midY - fit.height / 2 : r.minY,
                                 width: fit.width, height: fit.height)
                var c = ctx
                c.opacity = alpha
                if isMono { c.draw(Text(verbatim: shown).font(font(s)).foregroundColor(tint), in: CGRect(x: r.minX, y: r.minY, width: r.width + 40, height: r.height)) }
                else { c.draw(text, in: box) }
            default:
                let (path, head, dashed) = shape(m.shape, seed: seed)
                let e = inkEase(p)
                let drawn = path.trimmedPath(from: 0, to: e)
                let stroke = StrokeStyle(lineWidth: lit ? 2.1 : 1.8, lineCap: .round, lineJoin: .round, dash: dashed ? [5, 6] : [])
                if case .box(let r) = m.shape, e > 0.85 {
                    ctx.fill(Path(roundedRect: r.insetBy(dx: 1, dy: 1), cornerRadius: 3), with: .color((lit ? accent : .black).opacity(0.035 * (e - 0.85) / 0.15)))
                }
                ctx.drawLayer { l in
                    l.stroke(drawn, with: .color(color), style: stroke)
                    // The pencil's second, lighter pass.
                    l.stroke(drawn.applying(CGAffineTransform(translationX: 0.7, y: 0.6)), with: .color(color.opacity(0.18)), style: StrokeStyle(lineWidth: 0.9, lineCap: .round, dash: dashed ? [5, 6] : []))
                    if let head, e > 0.92 {
                        l.opacity = (e - 0.92) / 0.08
                        l.stroke(head, with: .color(color), style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
                    }
                }
            }
        }
    }

    private func shape(_ s: SketchMark.Shape, seed: Int) -> (Path, Path?, Bool) {
        switch s {
        case .box(let r): return (Pencil.box(r, seed: seed), nil, false)
        case .ellipse(let r): return (Pencil.ellipse(r, seed: seed), nil, false)
        case .prop(let name, let r): return (SketchProps.path(name, in: r, seed: seed), nil, false)
        case .path(let pts, let curved, let arrow, let dashed):
            let path = curved ? Pencil.curve(pts, seed: seed) : Pencil.line(pts, seed: seed, wobble: 0.7)
            let head: Path? = arrow && pts.count >= 2 ? Pencil.head(pts[pts.count - 1], from: curved ? pts[pts.count - 2] : pts[pts.count - 2], seed: seed + 5) : nil
            return (path, head, dashed)
        case .text, .wash, .drawing: return (Path(), nil, false)
        }
    }
}
