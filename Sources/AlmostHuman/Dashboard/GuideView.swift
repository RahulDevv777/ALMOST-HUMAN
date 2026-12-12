import AppKit
import SwiftUI
import AlmostHumanCore
import AlmostHumanMac

/// The setup guide: fills the dashboard the first time the app is opened, one step at a time. The step is kept, so the
/// restart that some permissions need comes back to the same place. "Setup guide" in the sidebar opens it again.
struct GuideView: View {
    @ObservedObject var model: AppModel
    let done: () -> Void
    @AppStorage("guide.step") private var saved = 0
    @State private var key: [String: String] = [:]

    private enum Step: CaseIterable { case welcome, abilities, name, brain, permissions, connections, use }
    private var step: Step { Step.allCases[min(max(saved, 0), Step.allCases.count - 1)] }
    private var last: Bool { step == Step.allCases.last }
    private var called: String { model.config.persona.displayName }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Step \(saved + 1) of \(Step.allCases.count)").font(.callout).foregroundStyle(.secondary)
                Dash.title(heading.0)
                Text(heading.1).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Dash.pad).padding(.top, 44).padding(.bottom, 12)
            content.scrollContentBackground(.hidden).frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: 12) {
                Button("Back") { saved -= 1 }.disabled(saved == 0)
                Spacer()
                HStack(spacing: 6) {
                    ForEach(Step.allCases.indices, id: \.self) { i in
                        Circle().fill(i == saved ? Dash.ink : Dash.line).frame(width: 7, height: 7)
                    }
                }
                .accessibilityHidden(true)
                Spacer()
                if !last { Button("Skip guide", action: finish).buttonStyle(.link) }
                Button(last ? "Open the dashboard" : "Next", action: next).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, Dash.pad).padding(.vertical, 16)
        }
        .background(Dash.paper)
    }

    private func next() {
        if step == .name { model.finishIntroduction() }
        if last { finish() } else { saved += 1 }
    }

    private func finish() {
        model.finishIntroduction()
        saved = 0
        done()
    }

    private var heading: (String, String) {
        switch step {
        case .welcome: ("Welcome to Almost Human", "A voice assistant that lives on your Mac. A few short steps and it is ready.")
        case .abilities: ("What it can do", "Ask in your own words. These are examples, not commands to memorise.")
        case .name: ("Name your assistant", "The name is also what wakes it. You can change it later in Settings, under Voice.")
        case .brain: ("Give it a brain", "It needs an AI service to think with. A free Google key is enough to start.")
        case .permissions: ("Allow what it needs", "macOS asks once, and the answer stays until you turn it off or remove the app. Scroll down for more.")
        case .connections: ("Connect your services", "Optional. Connect what you use now, or later in Settings, under Connections.")
        case .use: ("How to use \(called)", "That is everything. Here is how you talk to it.")
        }
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .welcome:
            rows([
                ("waveform", "You talk, it answers", "Speech is turned into text and the answer is spoken by your own Mac."),
                ("lock", "Your keys and memory stay here", "Keys are kept in the Mac Keychain. There is no Almost Human account or server."),
                ("network", "What leaves your Mac", "Your words as text, and screen pictures or files when a task needs them, go to the AI service you choose."),
                ("arrow.down.circle", "The first talk takes longer", "The speech and voice models are downloaded once, so stay online."),
            ])
        case .abilities:
            rows([
                ("macwindow", "Uses your Mac", "Opens apps, files and links. Reads your screen, clicks, types and circles what you ask about."),
                ("envelope", "Messages and mail", "Reads Gmail and Apple Mail, and writes Messages, WhatsApp, Slack and email."),
                ("calendar", "Your day", "Calendar, reminders, lists, notes, a morning briefing and scheduled messages."),
                ("globe", "Looks things up", "Searches the web, reads pages and researches in the background."),
                ("eye", "Keeps watch", "Say \"keep an eye on\" a page, a sender or an app, and it tells you when something changes."),
                ("pencil.and.outline", "Teaches", "Draws on its board while it explains, and can save the lesson as a note."),
                ("brain.head.profile", "Remembers and focuses", "Keeps what you tell it, learns your shortcuts and runs focus timers."),
                ("hand.raised", "Asks before anything risky", "Email, deleting, paying, overwriting and risky commands wait for your yes. It never enters passwords."),
            ])
        case .name:
            Form {
                IdentityForm(model: model)
                Button("Hear the voice") { model.speakSample() }
                if !model.voiceNote.isEmpty { Text(model.voiceNote).font(.caption).foregroundStyle(.secondary) }
            }
            .formStyle(.grouped)
        case .brain:
            Form {
                Section("Paste a key (saved in your Mac's Keychain)") {
                    keyRow("Google Gemini", id: "gemini", link: "https://aistudio.google.com/apikey")
                }
                Text("Press \"Get one\", sign in on that page, create a key, copy it and paste it here. Other services, backups and a model that runs on your Mac, are in Settings, under Brain.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .formStyle(.grouped)
        case .permissions: PermissionsView()
        case .connections: ConnectionsTab(model: model).padding(.horizontal, 12)
        case .use:
            rows([
                ("keyboard", "Tap the right Shift key", "It starts listening. Talk, then stop talking. Tap right Shift again to turn it off."),
                ("mic", "Or say \"Hey \(called)\"", "Wakes it without the keyboard. The switch for this is in Settings, under Voice."),
                ("bubble.left.and.bubble.right", "Interrupt any time", "Start talking while it speaks and it stops to listen."),
                ("menubar.rectangle", "The icon in the menu bar", "Open the dashboard, talk, or quit. Closing the window does not quit."),
                ("person.wave.2", "Answer only your voice", "Settings, under Voice, can learn your voice so the TV and other people are ignored."),
                ("sparkles", "Try saying", "\"What's on my screen?\"  \"Remind me to call back at five.\"  \"Open my downloads folder.\""),
            ])
        }
    }

    private func rows(_ items: [(String, String, String)]) -> some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: 8, alignment: .top)], spacing: 8) {
                ForEach(items, id: \.1) { icon, title, text in
                    Tile(padding: 12) {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: icon).font(.system(size: 16)).frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(title).font(.system(size: 13, weight: .semibold))
                                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .frame(maxWidth: 900)
            .padding(.horizontal, Dash.pad).padding(.vertical, 8)
        }
    }

    private func keyRow(_ label: String, id: String, link: String) -> some View {
        HStack {
            Text(label).frame(width: 170, alignment: .leading)
            if model.keys.key(for: id) != nil {
                Label("Saved", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Spacer()
            } else {
                SecureField("Paste key", text: Binding(get: { key[id] ?? "" }, set: { key[id] = $0 })).labelsHidden()
                Button("Save") { model.saveKey(key[id] ?? "", for: id); key[id] = nil }
                Link("Get one", destination: URL(string: link)!)
            }
        }
    }
}
