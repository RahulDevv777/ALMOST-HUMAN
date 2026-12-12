import SwiftUI
import AlmostHumanCore

/// A card drawn in Ink: on dark glass, each part drawing itself on in turn, in the persona's colour.
struct InkCardView: View {
    let card: Card
    let style: InkStyle
    /// Set when the card is too tall for the screen.
    var scrollHeight: CGFloat?
    var close: () -> Void

    @State private var start = Date()
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var calm

    private var timing: InkTiming { InkTiming(parts: partCount) }
    private var partCount: Int {
        switch card.kind {
        case .table: card.rows.count + 1
        case .bars, .parts, .timeline, .maths: max(1, card.rows.count)
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: calm || isDone)) { tl in
            let t = calm ? 99 : tl.date.timeIntervalSince(start)
            InkSlate(title: card.title, style: style, edge: inkEase(t / (timing.duration + 0.4)), close: close) {
                if let h = scrollHeight {
                    ScrollView { entries(t) }.frame(height: h)
                } else {
                    entries(t)
                }
                if let f = card.footer, card.kind != .parts {
                    Text(verbatim: f).font(InkStyle.strong).foregroundStyle(style.accent).opacity(p(partCount - 1, t))
                }
            }
        }
        .opacity(shown ? 1 : 0)
        .onAppear {
            start = Date()
            withAnimation(.easeOut(duration: calm ? 0.35 : 0.18)) { shown = true }
        }
    }

    private var isDone: Bool { Date().timeIntervalSince(start) > timing.duration + 0.6 }

    /// How far part `i` has drawn, eased like a pen.
    private func p(_ i: Int, _ t: TimeInterval) -> Double { calm ? 1 : inkEase(timing.progress(i, at: t)) }

    private func words(_ s: String, _ font: Font = InkStyle.label, _ color: Color? = nil) -> some View {
        Text(verbatim: s).font(font).foregroundStyle(color ?? style.ink).fixedSize(horizontal: false, vertical: true)
    }

    /// A part fading up into place as it draws.
    private func arriving(_ i: Int, _ t: TimeInterval) -> some ViewModifier { Arrive(amount: p(i, t)) }

    @ViewBuilder private func entries(_ t: TimeInterval) -> some View {
        switch card.kind {
        case .table: table(t)
        case .bars: bars(t)
        case .parts: parts(t)
        case .timeline: timeline(t)
        case .maths: sums(t)
        }
    }

    // MARK: table: no grid; a header, one drawn line under it, rows arriving one by one.

    private func table(_ t: TimeInterval) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 9) {
            GridRow {
                ForEach(Array(card.header.enumerated()), id: \.offset) {
                    words($0.element.uppercased(), InkStyle.small, style.dim).tracking(0.6)
                }
            }
            .modifier(arriving(0, t))
            InkLine(progress: p(0, t)).stroke(style.accent, style: StrokeStyle(lineWidth: InkStyle.stroke, lineCap: .round))
                .inkGlow(style.accent, 3).frame(height: 2).gridCellColumns(max(1, card.header.count))
            ForEach(Array(card.rows.enumerated()), id: \.offset) { row in
                GridRow {
                    ForEach(Array(row.element.enumerated()), id: \.offset) { cell in
                        words(cell.element, cell.offset == 0 ? InkStyle.strong : InkStyle.label, cell.offset == 0 ? style.ink : style.ink.opacity(0.86))
                    }
                }
                .modifier(arriving(row.offset + 1, t))
            }
        }
    }

    // MARK: bars: a line that grows to its length over a faint track.

    private func bars(_ t: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            ForEach(Array(zip(card.rows, card.lengths).enumerated()), id: \.offset) { item in
                let (row, length) = item.element
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline) {
                        words(row[0])
                        Spacer(minLength: 8)
                        words(row.dropFirst().joined(separator: "  ·  "), InkStyle.number, style.dim)
                    }
                    GeometryReader { space in
                        ZStack(alignment: .leading) {
                            Capsule().fill(style.faint).frame(height: 3)
                            Capsule().fill(style.accent).frame(width: max(3, space.size.width * length * p(item.offset, t)), height: 3)
                                .inkGlow(style.accent, 3)
                        }
                        .frame(maxHeight: .infinity)
                    }
                    .frame(height: 6)
                }
                .modifier(arriving(item.offset, t))
            }
        }
    }

    // MARK: parts: a ring drawn arc by arc, the total in its centre, a legend beside it.

    private func parts(_ t: TimeInterval) -> some View {
        HStack(alignment: .center, spacing: 18) {
            ZStack {
                Circle().stroke(style.faint, lineWidth: 6)
                ForEach(Array(card.lengths.enumerated()), id: \.offset) { item in
                    let from = card.lengths.prefix(item.offset).reduce(0, +)
                    let gap = card.lengths.count > 1 ? min(0.008, item.element / 3) : 0
                    Circle()
                        .trim(from: from + gap, to: from + gap + max(0, item.element - 2 * gap) * p(item.offset, t))
                        .stroke(style.accent.opacity(shade(item.offset)), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .inkGlow(style.accent, 2.5)
                }
                if let f = card.footer {
                    VStack(spacing: 1) {
                        words("TOTAL", InkStyle.small, style.dim).tracking(0.6)
                        words(f.replacingOccurrences(of: "Total ", with: ""), InkStyle.strong).multilineTextAlignment(.center)
                    }
                    .padding(10)
                    .opacity(p(partCount - 1, t))
                }
            }
            .frame(width: 118, height: 118)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(card.rows.enumerated()), id: \.offset) { row in
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Circle().fill(style.accent.opacity(shade(row.offset))).frame(width: 7, height: 7)
                        words(row.element[0])
                        Spacer(minLength: 6)
                        words(row.element.count > 2 ? row.element[2] : "", InkStyle.number, style.dim)
                    }
                    .modifier(arriving(row.offset, t))
                }
            }
        }
    }

    private func shade(_ i: Int) -> Double { max(0.3, 1 - Double(i) * 0.14) }

    // MARK: timeline: a line drawing down; each dot pops in as the line reaches it.

    private func timeline(_ t: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(card.rows.enumerated()), id: \.offset) { row in
                HStack(alignment: .top, spacing: 12) {
                    words(row.element[0], InkStyle.strong, style.accent).frame(width: 86, alignment: .trailing)
                    Circle().fill(style.accent).frame(width: 7, height: 7).padding(.top, 5)
                        .scaleEffect(0.4 + 0.6 * p(row.offset, t)).inkGlow(style.accent, 3)
                    words(row.element[1])
                    Spacer(minLength: 0)
                }
                .modifier(arriving(row.offset, t))
            }
        }
        .background(alignment: .topLeading) {
            GeometryReader { space in
                InkLine(progress: calm ? 1 : inkEase(min(1, (calm ? 99 : t) / timing.duration)), vertical: true)
                    .stroke(style.accent.opacity(0.55), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                    .frame(width: 2, height: max(0, space.size.height - 14))
                    .offset(x: 86 + 12 + 2.5, y: 8)
            }
        }
    }

    // MARK: maths: each sum, then its answer drawn in in the accent colour.

    private func sums(_ t: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            ForEach(Array(card.rows.enumerated()), id: \.offset) { row in
                let r = row.element
                VStack(alignment: .leading, spacing: 3) {
                    if !r[0].isEmpty { words(r[0].uppercased(), InkStyle.small, style.dim).tracking(0.6) }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        words(r[1], InkStyle.number, style.ink.opacity(0.86))
                        words("=", InkStyle.number, style.dim)
                        words(r[2], .system(size: 17, weight: .semibold, design: .rounded).monospacedDigit(), style.accent)
                            .inkGlow(style.accent, 2).opacity(max(0, p(row.offset, t) * 1.4 - 0.4))
                    }
                }
                .modifier(arriving(row.offset, t))
            }
        }
    }
}

/// A straight line drawing itself from its start.
struct InkLine: Shape {
    var progress: Double
    var vertical = false
    func path(in r: CGRect) -> Path {
        var p = Path()
        if vertical {
            p.move(to: CGPoint(x: r.midX, y: r.minY)); p.addLine(to: CGPoint(x: r.midX, y: r.minY + r.height * progress))
        } else {
            p.move(to: CGPoint(x: r.minX, y: r.midY)); p.addLine(to: CGPoint(x: r.minX + r.width * progress, y: r.midY))
        }
        return p
    }
}

/// Fades a part up into place as it draws.
private struct Arrive: ViewModifier {
    let amount: Double
    func body(content: Content) -> some View {
        content.opacity(amount).offset(y: (1 - amount) * 6)
    }
}
