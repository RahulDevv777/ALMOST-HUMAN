import AlmostHumanCore
import SwiftUI

/// What she did, as one line per request: today open, earlier days folded away. Never what the owner said.
struct ActivityPage: View {
    @ObservedObject var model: AppModel
    @State private var moments: [ActivityStory.Moment] = []
    @State private var loaded = false
    @State private var failedOnly = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Dash.title("Activity")
                        Text("What was done for you, and whether it worked.").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("", selection: $failedOnly) {
                        Text("All").tag(false)
                        Text("Didn't work").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 200)
                }
                if !loaded {
                    ProgressView().controlSize(.small)
                } else if days.isEmpty {
                    Text(failedOnly ? "Nothing failed. Good." : "Nothing yet. Tap Right Shift and ask for something.")
                        .foregroundStyle(.secondary).padding(.top, 8)
                } else {
                    ForEach(Array(days.enumerated()), id: \.element.day) { i, group in
                        if i == 0 && Calendar.current.isDateInToday(group.day) {
                            VStack(alignment: .leading, spacing: 10) {
                                Dash.section("Today")
                                Tile(padding: 6) { MomentList(moments: group.items).padding(.horizontal, 10) }
                            }
                        } else {
                            DisclosureGroup {
                                Tile(padding: 6) { MomentList(moments: group.items).padding(.horizontal, 10) }.padding(.top, 8)
                            } label: {
                                HStack {
                                    Text(label(group.day)).font(.headline)
                                    Spacer()
                                    Text("\(group.items.count)").foregroundStyle(.secondary).monospacedDigit()
                                }
                            }
                        }
                    }
                }
            }
            .padding(Dash.pad)
            .frame(maxWidth: Dash.readable, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .task {
            while !Task.isCancelled {
                if let log = model.activity, let rows = try? await log.history(limit: 2000) { moments = ActivityStory.moments(rows) }
                loaded = true
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func label(_ day: Date) -> String {
        Calendar.current.isDateInYesterday(day) ? "Yesterday" : day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    private var days: [(day: Date, items: [ActivityStory.Moment])] {
        let cal = Calendar.current
        var order: [Date] = [], by: [Date: [ActivityStory.Moment]] = [:]
        for m in moments where !failedOnly || m.result == .failed {
            let d = cal.startOfDay(for: m.at)
            if by[d] == nil { order.append(d) }
            by[d, default: []].append(m)
        }
        return order.map { ($0, by[$0] ?? []) }
    }
}
