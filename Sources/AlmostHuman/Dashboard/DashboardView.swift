import AlmostHumanCore
import AppKit
import SwiftUI

/// Pages. The sidebar shows four; the old setting pages are sections of Settings (names kept, so links still work).
enum DashPage: String, CaseIterable, Identifiable {
    case home = "Home", activity = "Activity", tutor = "Tutor", settings = "Settings"
    case brains = "Brains", voice = "Voice", connections = "Connections", phone = "Phone", you = "You", permissions = "Permissions"
    var id: String { rawValue }
    static let sidebar: [DashPage] = [.home, .activity, .tutor]
    static let sections: [DashPage] = [.brains, .voice, .connections, .phone, .you, .permissions]
    /// The sidebar entry it lives under.
    var top: DashPage { Self.sections.contains(self) ? .settings : self }
    var icon: String {
        switch self {
        case .home: "house"
        case .activity: "clock"
        case .tutor: "graduationcap"
        case .settings: "gearshape"
        case .brains: "brain"
        case .voice: "waveform"
        case .connections: "link"
        case .phone: "phone"
        case .you: "person"
        case .permissions: "lock.shield"
        }
    }
    var label: String { self == .brains ? "Brain" : rawValue }
}

/// Almost Human's own window: a calm sidebar and one page. Black and white.
struct DashboardView: View {
    @ObservedObject var model: AppModel
    @AppStorage("dashboard.page") private var saved = DashPage.home.rawValue
    @AppStorage("dashboard.section") private var section = DashPage.brains.rawValue
    @AppStorage("guide.open") private var guiding = false
    @AppStorage("guide.done") private var guideDone = false
    private var page: DashPage { DashPage(rawValue: saved) ?? .home }

    var body: some View {
        Group {
            if guiding {
                GuideView(model: model) { guideDone = true; guiding = false }
            } else {
                HStack(spacing: 0) {
                    sidebar
                    Rectangle().fill(Dash.line).frame(width: 1)
                    detail.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(minWidth: 860, minHeight: 560)
        .background(Dash.paper)
        .tint(Dash.ink)
        .onAppear {
            // A new user: the guide, until it is finished or skipped.
            if !model.config.persona.introduced, !guideDone { guiding = true }
            settle()
        }
        .onChange(of: saved) { _, _ in settle() }
    }

    /// A link to an old setting page opens Settings on that section.
    private func settle() {
        if page.top == .settings, page != .settings { section = page.rawValue; saved = DashPage.settings.rawValue }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                // The app icon's own artwork without the tile. No outline: the menu bar's blunts the points.
                AssistantMark().fill(.primary).frame(width: 34, height: 34)
                Text("Almost Human").font(.system(size: 17, weight: .bold))
            }
            .padding(.horizontal, 10).padding(.top, 44).padding(.bottom, 24)
            .accessibilityElement(children: .combine)
            ForEach(Array(DashPage.sidebar.enumerated()), id: \.element.id) { i, p in item(p, key: i + 1) }
            Spacer()
            Button { guiding = true } label: {
                Label("Setup guide", systemImage: "questionmark.circle")
                    .font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10).frame(height: 34).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            item(.settings, key: 4)
                .padding(.bottom, 16)
        }
        .padding(.horizontal, 12)
        .frame(width: Dash.sidebarWidth)
        .background(Dash.soft)
    }

    private func item(_ p: DashPage, key: Int) -> some View {
        let on = page.top == p
        return Button { saved = p.rawValue } label: {
            Label(p.label, systemImage: p.icon)
                .font(.system(size: 13, weight: on ? .semibold : .regular))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10).frame(height: 34)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(on ? Dash.ink : .clear))
                .foregroundStyle(on ? Dash.paper : Dash.ink)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(KeyEquivalent(Character("\(key)")), modifiers: .command)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var detail: some View {
        switch page.top {
        case .activity: ActivityPage(model: model)
        case .tutor: SettingsPage(title: "Tutor", subtitle: "Lessons explained to you that you kept.") { TutorTab(model: model) }
        case .settings: SettingsSections(model: model, section: $section)
        default: HomePage(model: model, assistant: model.coordinator, confirmer: model.confirmer, seeAll: { saved = DashPage.activity.rawValue })
        }
    }
}

/// A page title over one of the setting forms, on white.
struct SettingsPage<C: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var content: C
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Dash.title(title)
                if let subtitle { Text(subtitle).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, Dash.pad).padding(.top, Dash.pad).padding(.bottom, 8)
            content.scrollContentBackground(.hidden)
        }
    }
}

/// All settings on one page: a row of sections across the top, the chosen one below.
struct SettingsSections: View {
    @ObservedObject var model: AppModel
    @Binding var section: String
    private var current: DashPage { DashPage(rawValue: section).flatMap { DashPage.sections.contains($0) ? $0 : nil } ?? .brains }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Dash.title("Settings").padding(.horizontal, Dash.pad).padding(.top, Dash.pad).padding(.bottom, 16)
            HStack(spacing: 4) {
                ForEach(DashPage.sections) { s in
                    let on = s == current
                    Button { section = s.rawValue } label: {
                        Label(s.label, systemImage: s.icon)
                            .font(.system(size: 12, weight: on ? .semibold : .regular))
                            .padding(.horizontal, 12).frame(height: 30)
                            .background(Capsule().fill(on ? Dash.ink : Dash.soft))
                            .foregroundStyle(on ? Dash.paper : Dash.ink)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, Dash.pad).padding(.bottom, 4)
            Group {
                switch current {
                case .voice: VoiceTab(model: model)
                case .connections: ConnectionsTab(model: model)
                case .phone: PhoneTabHost(model: model)
                case .you: YouTab(model: model)
                case .permissions: PermissionsView()
                default: BrainsTab(model: model)
                }
            }
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 12)
        }
    }
}
