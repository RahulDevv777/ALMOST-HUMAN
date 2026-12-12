import SwiftUI
import AlmostHumanCore

/// Settings → Phone. Off until switched on. Her line is a free internet phone line (Linphone); the owner's phone has the Linphone app.
struct PhoneTabHost: View {
    @ObservedObject var model: AppModel
    var body: some View {
        if let phone = model.phone { PhoneTab(model: model, phone: phone) } else { Text("Phone is not available.").foregroundStyle(.secondary) }
    }
}

struct PhoneTab: View {
    @ObservedObject var model: AppModel
    @ObservedObject var phone: PhoneModel
    @State private var lineName = ""
    @State private var ownerLine = ""
    @State private var password = ""
    @State private var loaded = false

    private var name: String { model.config.persona.name }
    private var dirty: Bool { lineName != model.config.phone.lineName || ownerLine != model.config.phone.ownerLine }

    var body: some View {
        Form {
            Section {
                Toggle("Let \(name) phone me, and answer when I call", isOn: Binding(
                    get: { model.config.phone.enabled }, set: { model.config.phone.enabled = $0; model.save() }))
                Text(phone.status).font(.callout).foregroundStyle(.secondary)
            }
            Section("The two lines (the names from the Linphone app, without the part after @)") {
                TextField("Line name", text: $lineName, prompt: Text("for example almost-human-mac"))
                TextField("Your line name", text: $ownerLine, prompt: Text("the line on your phone"))
                Button("Save the names") {
                    model.config.phone.lineName = lineName.trimmingCharacters(in: .whitespaces)
                    model.config.phone.ownerLine = ownerLine.trimmingCharacters(in: .whitespaces)
                    model.save()
                }.disabled(!dirty)
            }
            Section("Line password (kept in your Mac's Keychain)") {
                if phone.hasPassword {
                    HStack { Text("A password is saved."); Spacer(); Button("Remove") { phone.removePassword() } }
                } else {
                    SecureField("Password", text: $password)
                    Button("Save password") { phone.savePassword(password); password = "" }.disabled(password.isEmpty)
                }
            }
            Text("Only your own line can ring it, and it only ever rings yours. It talks in turns: you speak, it thinks for a few seconds, then it answers. Your Mac must be on and awake. Calls end after 10 minutes.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            lineName = model.config.phone.lineName
            ownerLine = model.config.phone.ownerLine
        }
    }
}
