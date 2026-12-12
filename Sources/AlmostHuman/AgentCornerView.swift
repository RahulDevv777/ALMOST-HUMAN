import AppKit
import SwiftUI
import AlmostHumanCore

/// The corner: who is working in the background, on what, and what they came back with.
struct AgentCornerView: View {
    @ObservedObject var model: AppModel
    static let shownAtOnce = 4

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            ForEach(BackgroundAgents.corner(model.agentItems, atMost: Self.shownAtOnce)) { item in row(item) }
        }
        .padding(2)
    }

    private func row(_ item: BackgroundAgents.Item) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle().fill(item.question == nil ? colour(item.run.state) : .yellow).frame(width: 8, height: 8)
                Text("\(item.run.kind.capitalized) \(item.id) · \(item.run.title)").font(.caption.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 4)
                if !item.run.active {
                    Button { model.closeAgent(item.id) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                }
            }
            if let q = item.question {
                // Shown whole: a yes is only for what can be read.
                Text(q.text).font(.caption).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(status(item)).font(.caption2).foregroundStyle(.secondary).lineLimit(3)
            }
            HStack {
                if let q = item.question {
                    Button("Yes") { model.answerAgent(item.id, question: q.id, yes: true) }.buttonStyle(.borderedProminent)
                    Button("No") { model.answerAgent(item.id, question: q.id, yes: false) }
                    Spacer()
                }
                if item.run.active { Button("Stop") { model.stopAgent(item.id) } }
                else { Button("Open folder") { NSWorkspace.shared.open(URL(fileURLWithPath: item.run.folder)) } }
            }
            .controlSize(.small)
        }
        .padding(10)
        .frame(width: 280, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private func status(_ item: BackgroundAgents.Item) -> String {
        switch item.run.state {
        case .waiting: "Waiting for its turn"
        case .working: item.step.isEmpty ? "Thinking" : "Working: \(item.step)"
        case .done: "Done. \(item.run.line)"
        case .failed: "Not finished. \(item.run.line)"
        case .stopped: "Stopped. \(item.run.line)"
        }
    }

    private func colour(_ state: AgentRun.State) -> Color {
        switch state {
        case .waiting: .gray
        case .working: .blue
        case .done: .green
        case .failed: .orange
        case .stopped: .gray
        }
    }
}
