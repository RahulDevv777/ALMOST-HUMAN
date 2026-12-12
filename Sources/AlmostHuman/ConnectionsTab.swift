import AlmostHumanCore
import AlmostHumanMac
import SwiftUI

extension AppModel {
    /// Tries the service first; only one that answers is saved as connected. Returns what went wrong, or nil.
    func connect(_ id: String, key: String) async -> String? {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if let problem = await Connections.check(id, key: k.isEmpty ? nil : k, transport: connectionTransport) { return problem }
        do {
            if k.isEmpty { try keys.delete(for: Connections.keyName(id)) } else { try keys.save(k, for: Connections.keyName(id)) }
        } catch {
            return "I couldn't keep the key in the Keychain."
        }
        if !config.connections.contains(id) { config.connections.append(id) }
        save()
        return nil
    }

    /// A service the owner types in themselves. Tried first; saved only if it answers.
    func addCustom(name: String, address: String, key: String, signIn: Bool = false) async -> String? {
        let made: CustomConnection
        switch CustomConnection.make(name: name, address: address, existing: config.customConnections) {
        case .failure(let e): return e.message
        case .success(let c): made = c
        }
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if signIn {
            let (tokens, problem) = await browserSignIn(made.service)
            guard let tokens else { return problem }
            if let p = keepSignIn(made.id, tokens) { return p }
        } else {
            if let problem = await Connections.check(made.service, key: k.isEmpty ? nil : k, transport: connectionTransport) { return problem }
            do { if !k.isEmpty { try keys.save(k, for: Connections.keyName(made.id)) } } catch { return "I couldn't keep the key in the Keychain." }
        }
        config.customConnections.append(made)
        config.connections.append(made.id)
        save()
        return nil
    }

    /// Opens the service's own sign-in page in the browser, then tries what came back before keeping it.
    private func browserSignIn(_ service: ConnectionService, app: OAuthApp? = nil) async -> (OAuthTokens?, String?) {
        guard let url = service.url else { return (nil, "That service can't be connected yet.") }
        let tokens: OAuthTokens
        do {
            tokens = try await OAuth.signIn(server: url, app: app, transport: connectionTransport, receiver: LoopbackReceiver(),
                                            open: { NSWorkspace.shared.open($0) })
        } catch is CancellationError {
            return (nil, "Sign-in stopped.")
        } catch {
            return (nil, "Couldn't sign in to \(service.name): " + ((error as? MCPError)?.message(service.name) ?? "something went wrong."))
        }
        if let problem = await Connections.check(service, key: tokens.access, transport: connectionTransport) { return (nil, problem) }
        return (tokens, nil)
    }

    private func keepSignIn(_ id: String, _ t: OAuthTokens) -> String? {
        do {
            try keys.save(String(decoding: try JSONEncoder().encode(t), as: UTF8.self), for: Connections.signInName(id))
            try keys.delete(for: Connections.keyName(id))
        } catch { return "I couldn't keep the sign-in in the Keychain." }
        return nil
    }

    func signIn(_ id: String, app: OAuthApp? = nil) async -> String? {
        guard let service = ConnectionService.all.first(where: { $0.id == id }) else { return "That service can't be connected yet." }
        let (tokens, problem) = await browserSignIn(service, app: app)
        guard let tokens else { return problem }
        if let p = keepSignIn(id, tokens) { return p }
        if !config.connections.contains(id) { config.connections.append(id) }
        save()
        return nil
    }

    func disconnect(_ id: String) -> String? {
        config.connections.removeAll { $0 == id }
        config.customConnections.removeAll { $0.id == id }
        save()
        try? keys.delete(for: Connections.signInName(id))
        do { try keys.delete(for: Connections.keyName(id)) } catch { return "Disconnected, but the key couldn't be removed from the Keychain." }
        return nil
    }
}

/// What the catalog shows for a service: where it sits, whose logo, and one line about it.
private struct Listing: Identifiable {
    let id: String, group: String, domain: String, about: String
    var name = ""
    /// Set for a site with no direct connection: she opens it and uses it like you would.
    var site: URL? = nil

    static func site(_ name: String, _ group: String, _ domain: String, _ about: String, icon: String? = nil) -> Listing {
        Listing(id: "site-" + domain, group: group, domain: icon ?? domain, about: about, name: name, site: URL(string: "https://" + domain))
    }

    static let groups = ["Food and shopping", "Travel and tickets", "Work and planning", "Messages and media",
                         "Files and design", "Developer", "Money", "Research"]

    private static func on(_ id: String, _ group: String, _ domain: String, _ about: String) -> (String, Listing) {
        (id, Listing(id: id, group: group, domain: domain, about: about))
    }

    static let known: [String: Listing] = Dictionary(uniqueKeysWithValues: [
        on("swiggy", groups[0], "swiggy.com", "Order food"), on("zomato", groups[0], "zomato.com", "Restaurants and menus"),
        on("instamart", groups[0], "instamart.in", "Groceries"), on("dineout", groups[0], "dineout.co.in", "Tables and offers"),
        on("zepto", groups[0], "zepto.com", "Groceries"),
        on("bigbasket", groups[0], "bigbasket.com", "Groceries"),
        on("notion", groups[2], "notion.so", "Pages and notes"), on("atlassian", groups[2], "atlassian.com", "Issues and docs"),
        on("asana", groups[2], "asana.com", "Tasks and projects"), on("linear", groups[2], "linear.app", "Issues and projects"),
        on("monday", groups[2], "monday.com", "Team boards"), on("clickup", groups[2], "clickup.com", "Tasks and docs"),
        on("todoist", groups[2], "todoist.com", "To-do lists"), on("googlecalendar", groups[2], "https://ssl.gstatic.com/images/branding/product/2x/calendar_2020q4_48dp.png", "Your events"),
        on("cal", groups[2], "cal.com", "Meeting links"), on("calendly", groups[2], "calendly.com", "Meeting links"),
        on("fireflies", groups[2], "fireflies.ai", "Meeting notes"), on("granola", groups[2], "granola.ai", "Meeting notes"),
        on("hubspot", groups[2], "hubspot.com", "Customers"), on("attio", groups[2], "attio.com", "Customers"),
        on("intercom", groups[2], "intercom.com", "Support chats"),
        on("gmail", groups[3], "https://ssl.gstatic.com/images/branding/product/2x/gmail_2020q4_48dp.png", "Your email"), on("slack", groups[3], "slack.com", "Team messages"),
        on("googledrive", groups[4], "https://ssl.gstatic.com/images/branding/product/2x/drive_2020q4_48dp.png", "Your files"), on("dropbox", groups[4], "dropbox.com", "Your files"),
        on("canva", groups[4], "canva.com", "Designs"), on("miro", groups[4], "miro.com", "Whiteboards"),
        on("gamma", groups[4], "gamma.app", "Slides and pages"), on("airtable", groups[4], "airtable.com", "Tables"),
        on("webflow", groups[4], "webflow.com", "Websites"), on("wix", groups[4], "wix.com", "Websites"),
        on("vercel", groups[5], "vercel.com", "Deployments"), on("netlify", groups[5], "netlify.com", "Deployments"),
        on("cloudflare", groups[5], "cloudflare.com", "Sites and domains"), on("supabase", groups[5], "supabase.com", "Databases"),
        on("neon", groups[5], "neon.tech", "Databases"), on("sentry", groups[5], "sentry.io", "App errors"),
        on("github", groups[5], "github.com", "Code and issues"), on("gitlab", groups[5], "gitlab.com", "Code and issues"),
        on("posthog", groups[5], "posthog.com", "Product numbers"), on("mixpanel", groups[5], "mixpanel.com", "Product numbers"),
        on("amplitude", groups[5], "amplitude.com", "Product numbers"), on("apify", groups[5], "apify.com", "Web robots"),
        on("stripe", groups[6], "stripe.com", "Payments received"), on("paypal", groups[6], "paypal.com", "Payments received"),
        on("razorpay", groups[6], "razorpay.com", "Payments received"), on("square", groups[6], "squareup.com", "Sales"),
        on("huggingface", groups[7], "huggingface.co", "AI models"), on("deepwiki", groups[7], "deepwiki.com", "Explains code projects"),
        on("context7", groups[7], "context7.com", "Coding manuals"), on("exa", groups[7], "exa.ai", "Web search"),
        on("tavily", groups[7], "tavily.com", "Web search"), on("firecrawl", groups[7], "firecrawl.dev", "Reads web pages"),
        on("kiwi", groups[1], "kiwi.com", "Flight search"),
    ])

    static let sites: [Listing] = [
        site("Amazon", groups[0], "amazon.in", "Shopping"), site("Flipkart", groups[0], "flipkart.com", "Shopping"),
        site("Myntra", groups[0], "myntra.com", "Clothes"), site("AJIO", groups[0], "ajio.com", "Clothes"),
        site("Meesho", groups[0], "meesho.com", "Shopping"), site("Nykaa", groups[0], "nykaa.com", "Beauty"),
        site("Blinkit", groups[0], "blinkit.com", "Groceries"),
        site("MakeMyTrip", groups[1], "makemytrip.com", "Flights and hotels"), site("IRCTC", groups[1], "irctc.co.in", "Train tickets"),
        site("redBus", groups[1], "redbus.in", "Bus tickets"), site("BookMyShow", groups[1], "in.bookmyshow.com", "Movie tickets"),
        site("Uber", groups[1], "uber.com", "Rides"), site("Ola", groups[1], "olacabs.com", "Rides"), site("Rapido", groups[1], "rapido.bike", "Rides"),
        site("WhatsApp", groups[3], "web.whatsapp.com", "Messages", icon: "whatsapp.com"), site("Instagram", groups[3], "instagram.com", "Photos and messages"),
        site("LinkedIn", groups[3], "linkedin.com", "Work network"), site("X", groups[3], "x.com", "Posts"),
        site("YouTube", groups[3], "youtube.com", "Videos"), site("Spotify", groups[3], "open.spotify.com", "Music"),
        site("Netflix", groups[3], "netflix.com", "Films and shows"),
    ]
}

/// A service's own icon, fetched once and kept. Until it arrives (or if there is none), its first letter.
private struct Logo: View {
    let domain: String?
    let name: String
    var size: CGFloat = 36
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size / 4).fill(Color.white)
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit().padding(size / 7)
            } else {
                Text(name.prefix(1).uppercased()).font(.system(size: size * 0.45, weight: .semibold)).foregroundStyle(.black.opacity(0.7))
            }
        }
        .frame(width: size, height: size)
        .overlay(RoundedRectangle(cornerRadius: size / 4).strokeBorder(.black.opacity(0.1)))
        .accessibilityHidden(true)
        .task(id: domain) { image = await Self.load(domain) }
    }

    /// Only the built-in list's icons are asked for; nothing the owner typed or did is sent.
    private static func load(_ domain: String?) async -> NSImage? {
        guard let domain, let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let folder = caches.appendingPathComponent("ai.almosthuman.app/logos", isDirectory: true)
        let file = folder.appendingPathComponent(domain.replacingOccurrences(of: "/", with: "_") + ".png")
        if let kept = NSImage(contentsOf: file) { return kept }
        // A full address is a product's own icon, where the domain's icon is only the maker's.
        guard let url = URL(string: domain.hasPrefix("https://") ? domain : "https://www.google.com/s2/favicons?sz=128&domain=" + domain),
              let (data, reply) = try? await URLSession.shared.data(from: url),
              (reply as? HTTPURLResponse)?.statusCode == 200, let got = NSImage(data: data) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file)
        return got
    }
}

struct ConnectionsTab: View {
    @ObservedObject var model: AppModel
    @State private var search = ""
    @State private var onlyMine = false
    @State private var open: Open?

    private struct Open: Identifiable { let id: String }
    private let columns = [GridItem(.adaptive(minimum: 190), spacing: 10, alignment: .top)]

    /// Every card: the services that connect, then the plain websites.
    private var cards: [Listing] {
        let direct = ConnectionService.all.filter { $0.standing == .ready }.map { s in
            var l = Listing.known[s.id] ?? Listing(id: s.id, group: Listing.groups[7], domain: "", about: "")
            l.name = s.name
            return l
        }
        return direct + Listing.sites
    }

    private var shown: [Listing] {
        let words = search.trimmingCharacters(in: .whitespaces)
        return cards.filter { c in
            (!onlyMine || model.config.connections.contains(c.id))
                && (words.isEmpty || [c.name, c.about, c.group].contains { $0.localizedCaseInsensitiveContains(words) })
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    TextField("Search, e.g. food, Gmail, tickets", text: $search).textFieldStyle(.roundedBorder)
                    Picker("Show", selection: $onlyMine) { Text("All").tag(false); Text("Connected").tag(true) }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    Button("Add your own") { open = Open(id: "new") }
                }
                Text("Connect: Almost Human works inside the service when you say its name, and asks before changing anything. Open: no direct connection yet, it only opens the website. Almost Human never pays.")
                    .font(.caption).foregroundStyle(.secondary)

                if !model.config.customConnections.isEmpty, search.isEmpty {
                    section("Your own") {
                        ForEach(model.config.customConnections, id: \.id) { c in
                            card(Listing(id: c.id, group: "", domain: "", about: c.url.host ?? "", name: c.name))
                        }
                    }
                }
                ForEach(Listing.groups, id: \.self) { group in
                    let here = shown.filter { $0.group == group }
                    if !here.isEmpty { section(group) { ForEach(here) { card($0) } } }
                }
                if shown.isEmpty {
                    Text(onlyMine && search.isEmpty ? "Nothing connected yet." : "Nothing by that name. Use Add your own if the service gives you an MCP address.")
                        .foregroundStyle(.secondary)
                }
                if search.isEmpty, !onlyMine {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(ConnectionService.all, id: \.id) { s in
                            if case .cannot(let why) = s.standing { Text("\(s.name) can't be connected. \(why)") }
                        }
                        Text("Zapier and Home Assistant: paste their MCP address under Add your own. Not tried yet.")
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(item: $open) { o in ConnectionSheet(model: model, id: o.id) { open = nil } }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 10, content: content)
        }
    }

    private func card(_ c: Listing) -> some View {
        let on = model.config.connections.contains(c.id)
        return Button {
            if let site = c.site { NSWorkspace.shared.open(site) } else { open = Open(id: c.id) }
        } label: {
            HStack(spacing: 10) {
                Logo(domain: c.domain.isEmpty ? nil : c.domain, name: c.name)
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.name).font(.system(size: 13, weight: .semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Text(c.about).font(.caption).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                if on {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Text(c.site == nil ? "Connect" : "Open").font(.caption.weight(.medium)).foregroundStyle(.secondary).fixedSize()
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 66, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(on ? 0.3 : 0.08)))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(c.name), \(on ? "connected" : c.site == nil ? "connect" : "open website")")
    }
}

/// One service opened from its card: connect, sign in or disconnect. Or a new one of the owner's own.
private struct ConnectionSheet: View {
    @ObservedObject var model: AppModel
    let id: String
    let close: () -> Void
    @State private var key = ""
    @State private var appID = ""
    @State private var secret = ""
    @State private var newName = ""
    @State private var newAddress = ""
    @State private var busy = false
    @State private var note: String?
    @State private var work: Task<Void, Never>?

    private var service: ConnectionService? {
        ConnectionService.all.first { $0.id == id } ?? model.config.customConnections.first { $0.id == id }?.service
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Logo(domain: Listing.known[id]?.domain, name: service?.name ?? "+", size: 40)
                Text(service?.name ?? "Add your own").font(.title3.weight(.semibold))
                Spacer()
                Button("Close", action: close).keyboardShortcut(.cancelAction)
            }
            .padding([.horizontal, .top], 16)
            Form {
                if let s = service { known(s) } else { own }
                if let note { Text(note).font(.caption).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
        }
        .frame(width: 460, height: service?.ownApp == nil ? 320 : 420)
        .onDisappear { work?.cancel() }
    }

    /// Runs one attempt; closes the sheet when it worked.
    private func attempt(stoppable: Bool = false, _ go: @escaping @MainActor () async -> String?) {
        busy = true; note = nil
        let task = Task { @MainActor in
            note = await go()
            busy = false; work = nil
            if note == nil { close() }
        }
        if stoppable { work = task }
    }

    @ViewBuilder private func known(_ s: ConnectionService) -> some View {
        if s.lookOnly {
            Label("Look-up only: Almost Human can search and read here, but can't order, book or pay.", systemImage: "eye")
                .font(.callout)
        }
        if model.config.connections.contains(s.id) {
            LabeledContent("Connected" + (model.keys.key(for: Connections.signInName(s.id)) != nil ? ", signed in"
                : model.keys.key(for: Connections.keyName(s.id)).map { ", key " + KeychainKeyStore.lastFour($0) } ?? ", no key")) {
                Button("Disconnect") { note = model.disconnect(s.id); if note == nil { close() } }
            }
        } else if s.signIn {
            Text("Opens \(s.name)'s own page in your browser. Sign in there and come back. Some companies only let well-known apps in; if so it will say.")
                .font(.caption).foregroundStyle(.secondary)
            if let own = s.ownApp {
                Text(own + "\n" + OAuthApp.returnAddress).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                TextField("Client ID", text: $appID)
                SecureField("Secret", text: $secret)
            }
            if busy {
                Button("Stop") { work?.cancel() }
            } else {
                Button("Sign in with browser") {
                    let app = s.ownApp == nil ? nil : OAuthApp(id: appID.trimmingCharacters(in: .whitespacesAndNewlines),
                                                               secret: secret.trimmingCharacters(in: .whitespacesAndNewlines))
                    attempt(stoppable: true) { await model.signIn(s.id, app: app) }
                }
                .disabled(s.ownApp != nil && appID.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } else {
            Text(s.keyHelp ?? "A key is optional. If you add one, make it read-only on the service's own website.")
                .font(.caption).foregroundStyle(.secondary)
            SecureField(s.needsKey ? "Key" : "Key (optional)", text: $key)
            Button(busy ? "Connecting…" : "Connect") { attempt { await model.connect(s.id, key: key) } }.disabled(busy)
        }
    }

    @ViewBuilder private var own: some View {
        TextField("Name you will say", text: $newName)
        TextField("Address (https://…)", text: $newAddress)
        SecureField("Key (if it needs one)", text: $key)
        HStack {
            Button(busy && work == nil ? "Connecting…" : "Add and connect") {
                attempt { await model.addCustom(name: newName, address: newAddress, key: key) }
            }
            .disabled(busy || newName.isEmpty || newAddress.isEmpty)
            Button("Sign in with browser instead") {
                attempt(stoppable: true) { await model.addCustom(name: newName, address: newAddress, key: "", signIn: true) }
            }
            .disabled(busy || newName.isEmpty || newAddress.isEmpty)
            if busy, work != nil { Button("Stop") { work?.cancel() } }
        }
        Text("Any service with an MCP address works here. Make the key read-only if the service lets you.")
            .font(.caption).foregroundStyle(.secondary)
    }
}
