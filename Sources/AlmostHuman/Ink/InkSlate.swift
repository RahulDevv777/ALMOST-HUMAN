import SwiftUI

/// The dark glass an Ink drawing sits on. Its edge draws itself on in the accent colour; the title is set in New York.
struct InkSlate<Content: View>: View {
    let title: String
    let style: InkStyle
    /// 0 to 1: how far the edge has drawn.
    let edge: Double
    var close: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: title).font(InkStyle.title).foregroundStyle(style.ink).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(style.dim)
                        .frame(width: 20, height: 20).background(Circle().fill(style.faint))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            content
        }
        .padding(EdgeInsets(top: 16, leading: 18, bottom: 18, trailing: 16))
        .frame(width: 380, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
            ZStack {
                shape.fill(.ultraThinMaterial)
                shape.fill(Color.black.opacity(0.78))
                shape.stroke(style.faint, lineWidth: 1)
                shape.trim(from: 0, to: edge).stroke(style.accent.opacity(0.45), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                    .inkGlow(style.accent, 3)
            }
        }
        .environment(\.colorScheme, .dark)
        .fixedSize(horizontal: false, vertical: true)
    }
}
