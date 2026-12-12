import AVFoundation
import Contacts
import EventKit
import Combine
import ApplicationServices
import CoreGraphics
import AlmostHumanCore
import AlmostHumanMac
import Speech
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        TabView {
            BrainsTab(model: model).tabItem { Label("Brains", systemImage: "brain") }
            VoiceTab(model: model).tabItem { Label("Voice", systemImage: "waveform") }
            YouTab(model: model).tabItem { Label("You", systemImage: "person") }
            ConnectionsTab(model: model).tabItem { Label("Connections", systemImage: "link") }
            PhoneTabHost(model: model).tabItem { Label("Phone", systemImage: "phone") }
            PermissionsView().tabItem { Label("Permissions", systemImage: "lock.shield") }
        }
        .padding(20)
        .frame(width: 560, height: 470)
    }
}

struct BrainsTab: View {
    @ObservedObject var model: AppModel
    @State private var typed: [String: String] = [:]
    @State private var catalog: [String: [String]] = [:]
    @State private var newName = ""
    @State private var newAddress = ""
    @State private var newKey = ""
    @State private var addNote = ""

    private static let known: [(name: String, address: String)] = [
        ("OpenAI", "https://api.openai.com/v1"),
        ("OpenRouter", "https://openrouter.ai/api/v1"),
        ("Groq", "https://api.groq.com/openai/v1"),
        ("Mistral", "https://api.mistral.ai/v1"),
        ("DeepSeek", "https://api.deepseek.com/v1"),
        ("Together", "https://api.together.xyz/v1"),
        ("Anthropic", "https://api.anthropic.com/v1"),
    ]
    /// Every brain that needs a key (the Mac's own Ollama does not).
    private var keyed: [ProviderConfig] { model.config.providers.filter { $0.id != "ollama" } }

    var body: some View {
        Form {
            Section("Which brain is in use?") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.config.routing.localMode ? "Offline (on this Mac)" : "Online")
                        Text(model.config.routing.localMode
                             ? "Simpler and slower, but private and works without internet. It can't look at your screen."
                             : "The main brain, with the offline one as the last backup.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    BrainToggle(model: model)
                }
                Text("You can also say \"switch to your local brain\" or \"switch back to online\".").font(.caption).foregroundStyle(.secondary)
            }
            Section("Keys (kept in your Mac's Keychain)") {
                ForEach(keyed, id: \.id) { p in
                    keyRow(p.label, id: p.id, text: Binding(get: { typed[p.id] ?? "" }, set: { typed[p.id] = $0 }), link: Self.link(p.id))
                }
            }
            Section("Add any other brain") {
                Menu("Pick a service") {
                    ForEach(Self.known, id: \.name) { k in
                        Button(k.name) { newName = k.name; newAddress = k.address }
                    }
                }
                TextField("Name", text: $newName)
                TextField("Address (https://…/v1)", text: $newAddress)
                SecureField("Paste key", text: $newKey)
                HStack {
                    Button("Add") {
                        if let problem = model.addProvider(name: newName, address: newAddress, key: newKey) { addNote = problem }
                        else {
                            let id = String(newName.lowercased().filter { $0.isLetter || $0.isNumber })
                            addNote = "Added."; newName = ""; newAddress = ""; newKey = ""
                            Task { catalog[id] = await model.models(for: id) }
                        }
                    }
                    if !addNote.isEmpty { Text(addNote).font(.caption).foregroundStyle(addNote == "Added." ? Color.secondary : Color.red) }
                }
                Text("Works with any service that follows the OpenAI style: OpenAI, OpenRouter, Groq, Mistral, DeepSeek, LM Studio, and more.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Which brain Almost Human uses") {
                modelPicker("Main brain", ref: Binding(get: { model.config.routing.main }, set: { model.config.routing.main = $0; model.save() }))
                modelPicker("Backup", ref: Binding(get: { model.config.routing.fallbacks.first }, set: {
                    model.config.routing.fallbacks = $0.map { [$0] } ?? []; model.save()
                }))
                if let p = model.probing { Text(p).font(.caption) }
                ForEach(problems, id: \.self) { Text($0).foregroundStyle(.red).font(.caption) }
            }
        }
        .formStyle(.grouped)
        .task { for p in keyed.map(\.id) where model.keys.key(for: p) != nil { catalog[p] = await model.models(for: p) } }
    }

    private var problems: [String] {
        var probes: [ModelRef: ProbeResult] = [:]
        for (k, v) in model.config.probes { if let r = ModelRef(k) { probes[r] = v } }
        return model.config.routing.problems(probes: probes)
    }

    private func keyRow(_ label: String, id: String, text: Binding<String>, link: String) -> some View {
        HStack {
            Text(label).frame(width: 120, alignment: .leading)
            if let k = model.keys.key(for: id) {
                Text(KeychainKeyStore.lastFour(k)).foregroundStyle(.secondary)
                Spacer()
                Button("Remove") {
                    if ["gemini", "nvidia"].contains(id) { model.removeKey(for: id) } else { model.removeProvider(id) }
                    catalog[id] = nil
                }
            } else {
                SecureField("Paste key", text: text)
                Button("Save") {
                    model.saveKey(text.wrappedValue, for: id); text.wrappedValue = ""
                    Task { catalog[id] = await model.models(for: id) }
                }
                if let u = URL(string: link) { Link("Get one", destination: u) }
            }
        }
    }

    private static func link(_ id: String) -> String {
        switch id {
        case "nvidia": "https://build.nvidia.com"
        case "gemini": "https://aistudio.google.com/apikey"
        default: ""
        }
    }

    private func modelPicker(_ label: String, ref: Binding<ModelRef?>) -> some View {
        let options = keyed.map(\.id).flatMap { p in (catalog[p] ?? []).map { ModelRef("\(p):\($0)")! } }
        let all = Array(Set(options + [ref.wrappedValue].compactMap { $0 })).sorted { $0.description < $1.description }
        return HStack {
            Picker(label, selection: ref) {
                Text("None").tag(ModelRef?.none)
                ForEach(all, id: \.self) { r in Text(probeMark(r) + r.description).tag(Optional(r)) }
            }
            if let r = ref.wrappedValue { Button("Check") { Task { await model.probe(r) } } }
        }
    }

    private func probeMark(_ r: ModelRef) -> String {
        guard let p = model.config.probes[r.description] else { return "" }
        return p.toolCalls && p.images ? "✓ " : p.toolCalls ? "◐ " : "✗ "
    }
}

struct VoiceTab: View {
    private func feel(_ m: OrbMood) {
        mood = m
        Task { try? await Task.sleep(for: .seconds(5)); mood = .none }
    }
    private func show(_ state: AssistantState, for seconds: Double) {
        shown = state
        Task { try? await Task.sleep(for: .seconds(seconds)); shown = .idle }
    }

    @ObservedObject var model: AppModel
    @State private var shown = AssistantState.idle
    @State private var mood = OrbMood.none
    var body: some View {
        Form {
            Section {
                HStack {
                    Spacer()
                    OrbView(state: shown, level: 0, mood: mood).frame(width: 190, height: 190)
                    Spacer()
                }
                HStack {
                    Spacer()
                    Button("Wake up") { show(.listening, for: 2.2) }
                    Button("Thank you") { feel(.thanks) }
                    Button("Hello") { feel(.greeting) }
                    Button("Bad \(model.config.persona.displayName)") { feel(.scold) }
                    Button("Cross") { show(.error("preview"), for: 2.5) }
                    Spacer()
                }
                Text("Move your mouse near the orb. Its eyes follow it.").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .center)
            }
            Section("Your assistant") { IdentityForm(model: model) }
            Picker("Where it shows", selection: Binding(get: { model.config.voice.presence }, set: { model.config.voice.presence = $0; model.save() })) {
                ForEach(PresenceMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Text("Notch and orb: quick answers come out of the notch, and the orb comes down for drawings, cards and questions.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Show what we say on screen", isOn: Binding(get: { model.config.voice.showWords }, set: { model.config.voice.showWords = $0; model.save() }))
            Text("On: your words and the answer appear under the notch. Off: voice only.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Sound and trackpad tap", isOn: Binding(get: { model.config.voice.sounds }, set: { model.config.voice.sounds = $0; model.save() }))
            Text("A soft bubble when it wakes and sleeps, and a light tap on the trackpad.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text("Speed")
                Slider(value: Binding(get: { model.config.voice.speed }, set: { model.config.voice.speed = $0 }), in: 0.8...1.2) { editing in
                    if !editing { model.save() }
                }
                Text(String(format: "%.2f×", model.config.voice.speed)).monospacedDigit()
            }
            Button("Hear it") { model.speakSample() }
            if !model.voiceNote.isEmpty { Text(model.voiceNote).font(.caption).foregroundStyle(.secondary) }
            Toggle("Wake up when I say \"Hey \(model.config.persona.displayName)\"", isOn: Binding(get: { model.config.voice.wakeWord }, set: { model.config.voice.wakeWord = $0; model.save() }))
            VoiceIDSection(model: model)
            Toggle("Let me interrupt by talking", isOn: Binding(get: { model.config.voice.interrupt }, set: { model.config.voice.interrupt = $0; model.save() }))
            Text("While an answer is spoken the mic stays on, with the assistant's own voice taken out of it.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Almost Human's voice runs on this Mac (Kokoro). Hearing \"Hey \(model.config.persona.displayName)\" uses your Mac's on-device speech recognition; nothing is sent anywhere.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}

/// How simply Almost Human explains and teaches. One switch on at a time; Caveman is the default.
struct TutorTab: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Form {
            Section {
                ForEach(TutorLevel.allCases, id: \.self) { level in
                    Toggle(isOn: Binding(get: { model.config.tutor == level }, set: { on in
                        guard on, model.config.tutor != level else { return }
                        model.config.tutor = level
                        model.save()
                    })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(level.title) explanation")
                            Text(level.blurb).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.switch)
                }
            } footer: {
                Text("When \(model.config.persona.displayName) explains or teaches, it draws on its board and says it at this level.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            LessonNotesSection(name: model.config.persona.displayName)
        }
        .formStyle(.grouped)
    }
}

/// Lesson notes she saved after explaining (she asks first). Newest first; click one to read it.
struct LessonNotesSection: View {
    let name: String
    private let lessons = Lessons(home: NSHomeDirectory())
    @State private var items: [Lessons.Item] = []
    @State private var open: Lessons.Item?

    var body: some View {
        Section {
            if items.isEmpty {
                Text("No notes yet. After \(name) explains something, it asks \"Should I save this as a note?\" Say yes and it appears here.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(items, id: \.path) { item in
                Button { open = item } label: {
                    HStack {
                        Image(systemName: "doc.text").foregroundStyle(.secondary)
                        Text(item.title)
                        Spacer()
                        Text(item.modified, format: .dateTime.day().month().hour().minute()).font(.caption).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        } header: {
            HStack {
                Text("Notes")
                Spacer()
                Button("Open folder") {
                    try? FileManager.default.createDirectory(atPath: lessons.folder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(URL(fileURLWithPath: lessons.folder))
                }
                .buttonStyle(.link).font(.caption)
            }
        }
        .onAppear { items = lessons.list() }
        .onReceive(Timer.publish(every: 3, on: .main, in: .common).autoconnect()) { _ in
            let now = lessons.list()
            if now != items { items = now }
        }
        .sheet(item: Binding(get: { open.map(LessonSheetItem.init) }, set: { open = $0?.item })) { s in
            LessonReader(title: s.item.title, text: lessons.text(s.item)) { open = nil }
        }
    }
}

private struct LessonSheetItem: Identifiable {
    let item: Lessons.Item
    var id: String { item.path }
}

/// Reads one lesson note: headings, paragraphs and code, laid out plainly.
struct LessonReader: View {
    let title: String, text: String
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(.title2.bold())
                Spacer()
                Button("Done", action: done).keyboardShortcut(.defaultAction)
            }
            .padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(Self.blocks(text).enumerated()), id: \.offset) { _, block in
                        switch block {
                        case .heading(let t, let level):
                            Text(t).font(level <= 1 ? .title3.bold() : .headline).padding(.top, 6)
                        case .code(let t):
                            Text(t).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                        case .rule:
                            Divider().padding(.vertical, 6)
                        case .text(let t):
                            Text((try? AttributedString(markdown: t, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(t))
                                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
        }
        .frame(minWidth: 560, idealWidth: 640, minHeight: 440, idealHeight: 500)   // fits inside the smallest dashboard
    }

    enum Block { case heading(String, Int), code(String), rule, text(String) }

    static func blocks(_ s: String) -> [Block] {
        var out: [Block] = [], para: [String] = [], code: [String]?, first = true
        func flush() { if !para.isEmpty { out.append(.text(para.joined(separator: "\n"))); para = [] } }
        for line in s.components(separatedBy: "\n") {
            if line.hasPrefix("```") {
                if let c = code { out.append(.code(c.joined(separator: "\n"))); code = nil } else { flush(); code = [] }
                continue
            }
            if code != nil { code!.append(line); continue }
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { flush(); continue }
            if t == "---" { flush(); out.append(.rule); continue }
            if t.hasPrefix("#") {
                flush()
                let level = t.prefix { $0 == "#" }.count
                // The file's own title is already at the top of the reader.
                if !(first && level == 1) { out.append(.heading(t.dropFirst(level).trimmingCharacters(in: .whitespaces), level)) }
                first = false
                continue
            }
            first = false
            para.append(line)
        }
        if let c = code { out.append(.code(c.joined(separator: "\n"))) }
        flush()
        return out
    }
}

struct YouTab: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Form {
            TextField("What should \(model.config.persona.displayName) call you?", text: Binding(get: { model.config.persona.addressAs }, set: { model.config.persona.addressAs = $0 }))
                .onSubmit { model.save() }
            Picker("Humour", selection: Binding(get: { model.config.persona.humor }, set: { model.config.persona.humor = $0; model.save() })) {
                Text("Playful").tag(Humor.playful); Text("A little").tag(Humor.light); Text("None").tag(Humor.off)
            }
            Toggle("Let \(model.config.persona.displayName) act (open apps, click, type) without asking", isOn: Binding(get: { model.config.safety.actionsEnabled }, set: { model.config.safety.actionsEnabled = $0; model.save() }))
            Text("Sending, paying, deleting and overwriting always ask first.").font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}

struct PermissionsView: View {
    @State private var tick = 0
    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            row("Microphone", "So Almost Human can hear you.", ok: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, pane: "Privacy_Microphone") {
                AVCaptureDevice.requestAccess(for: .audio) { _ in }
            }
            row("Speech Recognition", "Only for hearing \"Hey \(Called.current)\".", ok: SFSpeechRecognizer.authorizationStatus() == .authorized, pane: "Privacy_SpeechRecognition") {
                SFSpeechRecognizer.requestAuthorization { _ in }
            }
            row("Screen Recording", "So Almost Human can see your screen when you ask.", ok: CGPreflightScreenCaptureAccess(), pane: "Privacy_ScreenCapture") {
                _ = CGRequestScreenCaptureAccess()
            }
            row("Accessibility", "So Right Shift works in every app.", ok: AXIsProcessTrusted(), pane: "Privacy_Accessibility") {
                _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            }
            row("Calendars", "So Almost Human can read and add events.", ok: EKEventStore.authorizationStatus(for: .event) == .fullAccess, pane: "Privacy_Calendars") {
                Task { _ = try? await EKEventStore().requestFullAccessToEvents() }
            }
            row("Reminders", "So Almost Human can read and add reminders.", ok: EKEventStore.authorizationStatus(for: .reminder) == .fullAccess, pane: "Privacy_Reminders") {
                Task { _ = try? await EKEventStore().requestFullAccessToReminders() }
            }
            row("Contacts", "So Almost Human can find who to message.", ok: CNContactStore.authorizationStatus(for: .contacts) == .authorized, pane: "Privacy_Contacts") {
                CNContactStore().requestAccess(for: .contacts) { _, _ in }
            }
            Section("Apps it can work with (optional)") {
                AppPermission(name: "Notes", id: "com.apple.Notes")
                AppPermission(name: "Mail", id: "com.apple.mail")
                AppPermission(name: "Messages", id: "com.apple.MobileSMS")
                AppPermission(name: "Safari", id: "com.apple.Safari")
            }
            HStack {
                Text("Screen Recording and Accessibility start working after a restart. macOS may ask about Screen Recording again now and then.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Restart Almost Human") { relaunch() }
            }
        }
        .formStyle(.grouped)
        .id(tick)
        .onReceive(timer) { _ in tick += 1 }
    }

    private func relaunch() {
        let again = NSWorkspace.OpenConfiguration()
        again.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: again) { _, error in
            if error == nil { DispatchQueue.main.async { NSApp.terminate(nil) } }
        }
    }

    private func row(_ name: String, _ why: String, ok: Bool, pane: String, ask: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle").foregroundStyle(ok ? .green : .orange)
            VStack(alignment: .leading) { Text(name); Text(why).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            if !ok {
                Button("Allow") { ask() }
                Button("Open Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
                }
            }
        }
    }
}


/// Teaching her the owner's voice, so she answers only them (not the TV, a video, or someone next to them).
struct VoiceIDSection: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Section("Only my voice") {
            if let step = model.voiceStep {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Sentence \(step.number) of \(step.of)").font(.caption).foregroundStyle(.secondary)
                    Text("\u{201C}\(step.sentence)\u{201D}").font(.title3.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                    switch step.phase {
                    case .ready: Label("Get ready: \(step.style)", systemImage: "hourglass").foregroundStyle(.secondary)
                    case .speaking: Label("Read it out loud now, in \(step.style)", systemImage: "mic.fill")
                    case .working: Label("Got it…", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                    case .failed(let why): Label(why, systemImage: "exclamationmark.circle").foregroundStyle(.red)
                    }
                    Button("Cancel") { model.cancelVoiceSetup() }.controlSize(.small)
                }
                .padding(.vertical, 4)
            } else if model.voicePrint != nil {
                Label("Your voice is learned.", systemImage: "checkmark.seal")
                Toggle("Answer only my voice", isOn: Binding(get: { model.config.voice.onlyMyVoice }, set: { model.config.voice.onlyMyVoice = $0; model.save() }))
                Text("Anyone else talking, a video, or the TV is ignored. If it ever ignores you, tap Right Shift and say it again, or turn this off.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Teach my voice again") { model.startVoiceSetup() }
                    Button("Forget my voice", role: .destructive) { model.forgetMyVoice() }
                }
            } else {
                Text("Read eight short sentences out loud, in slightly different ways (about a minute and a half). A numeric summary of your voice on this Mac only, never the recordings, and then answers only you.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Teach my voice") { model.startVoiceSetup() }
            }
            if !model.voiceNote.isEmpty { Text(model.voiceNote).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

/// Permission to work with one Apple app. macOS can only be asked while that app is running, so it is opened first.
struct AppPermission: View {
    let name: String, id: String
    @State private var allowed = false

    var body: some View {
        HStack {
            Image(systemName: allowed ? "checkmark.circle.fill" : "exclamationmark.circle").foregroundStyle(allowed ? .green : .orange)
            Text(name)
            Spacer()
            if !allowed { Button("Allow") { Task { await ask() } } }
        }
        // Only a running app can be checked, so a yes once seen is remembered for when it is closed.
        .task {
            let now = await Self.status(id, ask: false)
            if now != OSStatus(procNotFound) { UserDefaults.standard.set(now == noErr, forKey: "automation." + id) }
            allowed = UserDefaults.standard.bool(forKey: "automation." + id)
        }
    }

    private func ask() async {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            let quiet = NSWorkspace.OpenConfiguration()
            quiet.activates = false
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: quiet)
            try? await Task.sleep(for: .seconds(1))
        }
        let answer = await Self.status(id, ask: true)
        allowed = answer == noErr
        UserDefaults.standard.set(allowed, forKey: "automation." + id)
        // Said no before: macOS will not ask twice, so show where the switch is.
        if answer == OSStatus(errAEEventNotPermitted) {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
        }
    }

    private static func status(_ id: String, ask: Bool) async -> OSStatus {
        await Task.detached {
            let target = NSAppleEventDescriptor(bundleIdentifier: id)
            return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, ask)
        }.value
    }
}
