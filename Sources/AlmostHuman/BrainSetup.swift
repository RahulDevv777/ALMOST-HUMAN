import SwiftUI
import AlmostHumanCore
import AlmostHumanMac

/// Keys and brains, the same in the setup guide and in Settings: paste a key, then choose a main brain and a backup.
struct BrainSetup: View {
    @ObservedObject var model: AppModel
    @State private var typed: [String: String] = [:]
    @State private var catalog: [String: [String]] = [:]
    @State private var adding = false
    @State private var name = ""
    @State private var address = ""
    @State private var key = ""
    @State private var note = ""
    @State private var modelName = ""

    private struct Service { let id, label, address, link: String }
    private static let services = [
        Service(id: "gemini", label: "Google Gemini", address: "", link: "https://aistudio.google.com/apikey"),
        Service(id: "nvidia", label: "NVIDIA", address: "", link: "https://build.nvidia.com"),
        Service(id: "groq", label: "Groq", address: "https://api.groq.com/openai/v1", link: "https://console.groq.com/keys"),
        Service(id: "openai", label: "OpenAI", address: "https://api.openai.com/v1", link: "https://platform.openai.com/api-keys"),
        Service(id: "anthropic", label: "Anthropic", address: "https://api.anthropic.com/v1", link: "https://console.anthropic.com/settings/keys"),
        Service(id: "openrouter", label: "OpenRouter", address: "https://openrouter.ai/api/v1", link: "https://openrouter.ai/keys"),
        Service(id: "mistral", label: "Mistral", address: "https://api.mistral.ai/v1", link: "https://console.mistral.ai/api-keys"),
        Service(id: "xai", label: "xAI (Grok)", address: "https://api.x.ai/v1", link: "https://console.x.ai"),
        Service(id: "deepseek", label: "DeepSeek", address: "https://api.deepseek.com/v1", link: "https://platform.deepseek.com/api_keys"),
        Service(id: "together", label: "Together AI", address: "https://api.together.xyz/v1", link: "https://api.together.ai/settings/api-keys"),
        Service(id: "cerebras", label: "Cerebras", address: "https://api.cerebras.ai/v1", link: "https://cloud.cerebras.ai"),
    ]
    /// The listed services, then whatever the user added with the plus button.
    private var rows: [Service] {
        Self.services + model.config.providers
            .filter { p in p.id != "ollama" && !Self.services.contains { $0.id == p.id } }
            .map { Service(id: $0.id, label: $0.label, address: "", link: "") }
    }
    private var keyed: [Service] { rows.filter { model.keys.key(for: $0.id) != nil } }

    var body: some View {
        Section {
            ForEach(rows, id: \.id) { row($0) }
            if adding { addForm } else {
                Button { adding = true } label: { Label("Add your own", systemImage: "plus.circle") }.buttonStyle(.plain)
            }
        } header: {
            Text("Paste one key (kept in your Mac's Keychain)")
        } footer: {
            Text("When you save a key, Almost Human tries that service's models and picks the best one by itself: it must see your screen, use your Mac and answer fast. You can change it below.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
        }
        Section("Which brain to use") {
            picker("Main brain", Binding(get: { model.config.routing.main }, set: { choose($0) }))
            picker("Backup brain", Binding(get: { model.config.routing.fallbacks.first }, set: {
                model.config.routing.fallbacks = $0.map { [$0] } ?? []; model.save()
            }))
            // A service that gives no list of its models: the name is typed instead.
            ForEach(keyed.filter { catalog[$0.id]?.isEmpty == true }, id: \.id) { s in
                HStack {
                    TextField("\(s.label) model name", text: $modelName)
                    Button("Use") { if let r = ModelRef("\(s.id):\(modelName)") { choose(r); modelName = "" } }
                }
            }
            if !model.brainNote.isEmpty { Text(model.brainNote).font(.caption).foregroundStyle(.red) }
            if let p = model.probing { Text(p).font(.caption) }
            status("Main", model.config.routing.main)
            status("Backup", model.config.routing.fallbacks.first)
            HStack {
                if let id = serviceToPick {
                    Button("Pick the best for me") { Task { await model.pickBest(for: id) } }.disabled(model.probing != nil)
                }
                if let r = model.config.routing.main { Button("Check this brain") { Task { await model.probe(r) } } }
            }
        }
        .task(id: keyed.map(\.id)) {
            for s in keyed where catalog[s.id] == nil { catalog[s.id] = await model.models(for: s.id) }
            // A brain that is known not to use tools, or no brain although a key is saved: pick one without being asked.
            let main = model.config.routing.main
            // Also when the last check was only cut off by a speed limit.
            let useless = main.map {
                let c = model.config.probes[$0.description]
                // "pixels": an earlier version tested with a picture too small for some services.
                return c?.toolCalls == false || (c?.images == false && ["rate limited", "pixels"].contains { c?.error?.contains($0) == true })
            } ?? true
            if useless, model.probing == nil, let id = serviceToPick { await model.pickBest(for: id) }
        }
    }

    /// The service to pick a model from: the main brain's, else the first with a key.
    private var serviceToPick: String? {
        let mine = model.config.routing.main?.provider
        return keyed.first { $0.id == mine }?.id ?? keyed.first?.id
    }

    /// What the last check of a brain found, in plain words.
    @ViewBuilder private func status(_ role: String, _ ref: ModelRef?) -> some View {
        if let ref, let c = model.config.probes[ref.description] {
            let cut = !c.images && c.error?.contains("rate limited") == true
            let good = c.toolCalls && c.images
            Label("\(role): " + (good ? "can use tools and see your screen."
                  : cut ? "the screen check was cut off by the service's speed limit. Press Check this brain in a minute."
                  : c.toolCalls ? "can use tools, but cannot see your screen."
                  : "cannot use tools, so it cannot do things on your Mac."),
                  systemImage: good ? "checkmark.circle.fill" : "exclamationmark.circle")
                .font(.caption).foregroundStyle(good ? .green : .orange)
        }
    }

    private func choose(_ r: ModelRef?) {
        model.config.routing.main = r
        model.save()
    }

    private func row(_ s: Service) -> some View {
        HStack {
            Text(s.label).frame(width: 130, alignment: .leading)
            if model.keys.key(for: s.id) != nil {
                Label("Saved", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Spacer()
                Button("Remove") {
                    if ["gemini", "nvidia"].contains(s.id) { model.removeKey(for: s.id) } else { model.removeProvider(s.id) }
                    catalog[s.id] = nil
                }
            } else {
                SecureField("Paste key", text: Binding(get: { typed[s.id] ?? "" }, set: { typed[s.id] = $0 }), prompt: Text("Paste key"))
                    .labelsHidden().textFieldStyle(.roundedBorder)
                Button("Save") { save(s) }.disabled((typed[s.id] ?? "").isEmpty)
                if let u = URL(string: s.link), !s.link.isEmpty { Link("Get one", destination: u) }
            }
        }
    }

    private func save(_ s: Service) {
        let k = typed[s.id] ?? ""
        typed[s.id] = nil
        if model.config.provider(s.id) == nil { note = model.addProvider(name: s.label, address: s.address, key: k) ?? "" }
        else { model.saveKey(k, for: s.id) }
        if model.keys.key(for: s.id) != nil { Task { await model.pickBest(for: s.id) } }
    }

    private var addForm: some View {
        Group {
            TextField("Name", text: $name)
            TextField("Address (https://…/v1)", text: $address)
            SecureField("Paste key", text: $key)
            HStack {
                Button("Add") {
                    if let problem = model.addProvider(name: name, address: address, key: key) { note = problem }
                    else {
                        let id = model.config.providers.last?.id ?? ""
                        name = ""; address = ""; key = ""; note = ""; adding = false
                        Task { await model.pickBest(for: id) }
                    }
                }
                Button("Cancel") { adding = false; note = "" }
                if !note.isEmpty { Text(note).font(.caption).foregroundStyle(.red) }
            }
            Text("Any other service that follows the OpenAI style, or LM Studio on this Mac.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func picker(_ label: String, _ ref: Binding<ModelRef?>) -> some View {
        var all = keyed.flatMap { s in (catalog[s.id] ?? []).compactMap { ModelRef("\(s.id):\($0)") } }
        all += [model.config.routing.local, ref.wrappedValue].compactMap { $0 }
        let options = Array(Set(all)).sorted { $0.description < $1.description }
        return Picker(label, selection: ref) {
            Text("None").tag(ModelRef?.none)
            ForEach(options, id: \.self) { r in
                Text(r.provider == "ollama" ? "On this Mac: \(r.model)" : r.description).tag(Optional(r))
            }
        }
    }
}
