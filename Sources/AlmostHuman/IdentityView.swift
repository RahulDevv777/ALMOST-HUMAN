import SwiftUI
import AlmostHumanCore
import AlmostHumanMac

/// Name, he / she / they, and voice: the owner decides all three, and the name is also what wakes the assistant.
struct IdentityForm: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Group {
            TextField("Name", text: Binding(get: { model.config.persona.name }, set: { model.config.persona.name = $0 }),
                      prompt: Text(Called.fallback))
                .onSubmit { model.applyIdentity() }
            Text("Any name you like. It is also what wakes the assistant: say \"Hey \(model.config.persona.displayName)\".")
                .font(.caption).foregroundStyle(.secondary)
            Picker("Referred to as", selection: Binding(get: { model.config.persona.pronoun }, set: { model.config.persona.pronoun = $0; model.applyIdentity() })) {
                ForEach(Pronoun.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Voice", selection: Binding(get: { model.config.voice.voice }, set: { model.config.voice.voice = $0; model.save() })) {
                Section("Feminine voices") { ForEach(VoiceChoice.feminine, id: \.self) { Text(VoiceChoice.title($0)).tag($0) } }
                Section("Masculine voices") { ForEach(VoiceChoice.masculine, id: \.self) { Text(VoiceChoice.title($0)).tag($0) } }
            }
            Text("The voice and how the assistant is referred to are separate choices. Mix them any way you like.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onDisappear { model.applyIdentity() }
    }
}

/// Shown once, the first time the dashboard opens: name your assistant.
struct WelcomeSheet: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Meet your assistant").font(.system(size: 26, weight: .bold))
            Text("Give it a name, choose how it's referred to, and pick the voice you like. All of it can be changed later in Settings.")
                .foregroundStyle(.secondary)
            Form { IdentityForm(model: model) }.formStyle(.grouped).frame(height: 260)
            HStack {
                Button("Hear the voice") { model.speakSample() }
                Spacer()
                Button("Done") { model.finishIntroduction() }.keyboardShortcut(.defaultAction)
            }
            if !model.voiceNote.isEmpty { Text(model.voiceNote).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(28).frame(width: 520)
    }
}
