import AlmostHumanCore
import SwiftUI

/// The dashboard's look: black and white, like her notch pill (owner, 2026-12-11). Ink is black on white, white on
/// black in dark mode; red only when something didn't work, so it stands out. An 8-point rhythm.
enum Dash {
    static let ink = Color.primary
    static let paper = Color(nsColor: .textBackgroundColor)
    static let soft = Color.primary.opacity(0.04)
    static let line = Color.primary.opacity(0.09)
    static let fail = Color.red
    static let gap: CGFloat = 8
    static let pad: CGFloat = 32
    static let radius: CGFloat = 14
    static let sidebarWidth: CGFloat = 200
    static let readable: CGFloat = 720

    static func title(_ s: String) -> some View {
        Text(s).font(.system(size: 30, weight: .bold)).tracking(-0.5)
    }
    static func section(_ s: String) -> some View {
        Text(s.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(0.8).foregroundStyle(.secondary)
    }
}

/// A quiet card: a hairline border on white, no shadow.
struct Tile<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Dash.radius, style: .continuous).fill(Dash.paper))
            .overlay(RoundedRectangle(cornerRadius: Dash.radius, style: .continuous).strokeBorder(Dash.line, lineWidth: 1))
    }
}

/// What she did, one line per request. Status is an icon and a word, never colour alone.
struct MomentList: View {
    let moments: [ActivityStory.Moment]
    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(moments.enumerated()), id: \.element.id) { i, m in
                HStack(spacing: 12) {
                    Image(systemName: icon(m)).font(.system(size: 15)).foregroundStyle(m.result == .failed ? Dash.fail : Dash.ink)
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.title).lineLimit(1)
                        Text(detail(m)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 12)
                    Text(word(m)).font(.callout).foregroundStyle(m.result == .failed ? Dash.fail : .secondary)
                }
                .padding(.vertical, 10)
                .accessibilityElement(children: .combine)
                if i < moments.count - 1 { Divider().opacity(0.6) }
            }
        }
    }
    private func detail(_ m: ActivityStory.Moment) -> String {
        let time = m.at.formatted(.dateTime.hour().minute())
        return m.steps > 1 ? "\(time) · \(m.steps) steps" : time
    }
    private func icon(_ m: ActivityStory.Moment) -> String {
        switch m.result { case .worked: "checkmark.circle"; case .failed: "xmark.circle.fill"; case .notSure: "questionmark.circle"; case .note: "bell" }
    }
    private func word(_ m: ActivityStory.Moment) -> String {
        switch m.result { case .worked: "Done"; case .failed: "Didn't work"; case .notSure: "Not sure"; case .note: "" }
    }
}
