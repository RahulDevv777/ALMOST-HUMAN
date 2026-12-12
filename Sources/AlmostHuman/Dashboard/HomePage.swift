import AVFoundation
import AlmostHumanCore
import AlmostHumanMac
import SwiftUI

struct HomePage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var assistant: TurnCoordinator
    @ObservedObject var confirmer: OverlayConfirmer
    var seeAll: () -> Void = {}
    @State private var today: DaySummary?
    @State private var recent: [ActivityStory.Moment] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Dash.title(greeting)
                status
                if let q = confirmer.question {
                    Tile { Label("Waiting for your answer: \(q)", systemImage: "hand.raised").font(.body.weight(.medium)) }
                }
                HStack(spacing: 12) {
                    stat("Asked today", today?.requests)
                    stat("Things done", today?.actions)
                    stat("Didn't work", today?.failed, alarm: (today?.failed ?? 0) > 0)
                }
                if !model.watchList.isEmpty { watches }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Dash.section("Recent")
                        Spacer()
                        Button("See all", action: seeAll).buttonStyle(.plain).font(.callout.weight(.medium))
                    }
                    if recent.isEmpty {
                        Text("Nothing yet. Tap Right Shift and ask for something.").foregroundStyle(.secondary)
                    } else {
                        Tile(padding: 6) { MomentList(moments: recent).padding(.horizontal, 10) }
                    }
                }
            }
            .padding(Dash.pad)
            .frame(maxWidth: Dash.readable, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    /// The one card that matters: is she ready, and how to talk to her. Inverted, like her pill.
    private var status: some View {
        HStack(alignment: .center, spacing: 16) {
            Group {
                if case .error = assistant.state { Image(systemName: "exclamationmark.triangle").font(.system(size: 26, weight: .medium)) }
                else { AssistantMark().fill(style: FillStyle(eoFill: true)).frame(width: 34, height: 30) }
            }
            .frame(width: 36)
            VStack(alignment: .leading, spacing: 4) {
                Text(stateText).font(.system(size: 20, weight: .semibold))
                Text(stateHint).font(.callout).opacity(0.7)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                Label(micOK ? "Microphone on" : "Microphone off", systemImage: micOK ? "mic" : "mic.slash")
                Label(brainLine, systemImage: "brain")
                    .lineLimit(1).truncationMode(.middle)
                BrainToggle(model: model, onDark: true)
            }
            .font(.caption).opacity(0.7).frame(maxWidth: 220, alignment: .trailing)
        }
        .padding(22)
        .foregroundStyle(Dash.paper)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Dash.ink))
        .accessibilityElement(children: .combine)
    }

    private var watches: some View {
        VStack(alignment: .leading, spacing: 10) {
            Dash.section("Keeping an eye on")
            Tile(padding: 6) {
                VStack(spacing: 0) {
                    ForEach(Array(model.watchList.enumerated()), id: \.element.id) { i, w in
                        HStack(alignment: .center, spacing: 12) {
                            Image(systemName: w.kind == .mail ? "envelope" : w.kind == .web ? "globe" : "macwindow").frame(width: 20)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(w.what).lineLimit(1)
                                Text(Self.caption(w)).font(.caption).lineLimit(2)
                                    .foregroundStyle(w.paused || w.signIn != nil || w.missed > 0 ? Dash.fail : .secondary)
                            }
                            Spacer()
                            Button("Stop") { model.stopWatch(w.id) }.buttonStyle(.bordered).controlSize(.small)
                        }
                        .padding(.vertical, 10).padding(.horizontal, 10)
                        if i < model.watchList.count - 1 { Divider().opacity(0.6) }
                    }
                }
            }
        }
    }

    private func refresh() async {
        guard let log = model.activity else { return }
        let start = Calendar.current.startOfDay(for: Date())
        today = try? await log.summary(since: start)
        let rows = (try? await log.history(limit: 150)) ?? []
        recent = Array(ActivityStory.moments(rows).prefix(5))
    }

    private func stat(_ label: String, _ n: Int?, alarm: Bool = false) -> some View {
        Tile {
            VStack(alignment: .leading, spacing: 2) {
                Text(n.map(String.init) ?? "–").font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(alarm ? Dash.fail : Dash.ink)
                Text(label).font(.callout).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        return h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening"
    }
    private var brainLine: String {
        let r = model.config.routing
        if r.localMode, let l = r.local { return "\(l.description) (offline)" }
        return r.main?.description ?? "No brain chosen"
    }
    private var micOK: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }
    private var stateText: String {
        switch assistant.state {
        case .hidden, .idle: "Almost Human is ready"
        case .listening: "Listening"
        case .thinking: "Thinking"
        case .speaking: "Speaking"
        case .error: "Needs attention"
        }
    }
    private var stateHint: String {
        switch assistant.state {
        case .hidden, .idle: "Tap Right Shift to talk."
        case .listening: "Go ahead, I'm listening."
        case .thinking: "Working on what you asked."
        case .speaking: "Tap Right Shift to stop."
        case .error(let why): why
        }
    }
    private var stateIcon: String {
        switch assistant.state {
        case .error: "exclamationmark.triangle"
        case .listening: "waveform"
        case .thinking: "ellipsis"
        case .speaking: "speaker.wave.2"
        default: "circle.hexagongrid.fill"
        }
    }
}

extension HomePage {
    /// One line under a watch: how often, what kind, how she reports, and anything waiting on the owner.
    static func caption(_ w: Watch) -> String {
        if let s = w.signIn {
            switch s.step {
            case .paused: return "Paused: sign in on the page, then say \"done\""
            case .replied: return "Waiting for you to sign in"
            default: return "Needs you to sign in on the page that was opened"
            }
        }
        if w.paused, w.why == "cut" { return "Paused: you stopped it mid-update. Say \"resume watching\" to bring it back" }
        if w.paused { return w.why == "missed" ? "Paused after 3 missed calls: say \"resume\"" : "Paused: say \"resume\"" }
        let often = WatchAsk.often(w.interval).capitalizedFirst
        let kind: String
        switch w.mode {
        case .once: kind = "Once, then done"
        case .every: kind = often
        case .when: kind = "\(often), when it happens"
        case .new: kind = "\(often), only new things"
        }
        let how = w.tell == [.call, .mac] ? "calls you and tells you on the Mac" : w.tell.contains(.call) ? "calls you" : "tells you on the Mac"
        var line = "\(kind) · \(how)"
        if w.fails >= 3 { line += " · having trouble checking, still trying" }
        if w.missed > 0 { line += " · \(w.missed) missed call\(w.missed == 1 ? "" : "s")" }
        if !w.followUp.isEmpty { line += " · then: \(w.followUp)" }
        return line
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}


/// Online / Offline, the same switch as saying "switch to your local brain". Used on Home and in Settings → Brain.
struct BrainToggle: View {
    @ObservedObject var model: AppModel
    var onDark = false
    @State private var note = ""

    var body: some View {
        let offline = model.config.routing.localMode
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 0) {
                part("Online", on: !offline) { note = model.setOffline(false) ?? "" }
                part("Offline", on: offline) { note = model.setOffline(true) ?? "" }
            }
            .padding(2)
            .background(Capsule().fill((onDark ? Dash.paper : Dash.ink).opacity(0.14)))
            if !note.isEmpty { Text(note).font(.caption2).opacity(0.8).multilineTextAlignment(.trailing) }
        }
        .accessibilityElement(children: .contain)
    }

    private func part(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        let fill = onDark ? Dash.paper : Dash.ink, text = onDark ? Dash.ink : Dash.paper
        return Button(action: action) {
            Text(title).font(.caption.weight(.semibold))
                .padding(.horizontal, 12).padding(.vertical, 4)
                .foregroundStyle(on ? text : fill.opacity(0.8))
                .background(Capsule().fill(on ? fill : .clear))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
    }
}
