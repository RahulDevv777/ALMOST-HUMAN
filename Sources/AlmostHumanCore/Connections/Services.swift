import Foundation

/// An outside service on the built-in list. Nothing outside this list can be connected, and no address is ever typed in.
public struct ConnectionService: Sendable, Equatable {
    public enum Standing: Sendable, Equatable {
        case ready
        case notYet
        case cannot(String)
    }

    public let id: String
    public let name: String
    /// From the maker's own pages; set only for a ready service.
    public let url: URL?
    /// How the owner may name it aloud, lower case.
    let spoken: [String]
    public let standing: Standing
    /// Set when the service has no anonymous use: what the owner needs to make for it (read-only where it can be).
    public let keyHelp: String?
    public var needsKey: Bool { keyHelp != nil }
    /// Connected by signing in on the service's own website in the browser, with no key to type.
    public let signIn: Bool
    /// For a service that won't register Almost Human itself: how the owner makes their own app on its site first.
    public let ownApp: String?
    /// A service where money changes hands or places are booked: only its look-up actions are ever offered.
    public let lookOnly: Bool

    init(id: String, name: String, url: URL?, spoken: [String], standing: Standing, keyHelp: String? = nil, signIn: Bool = false, ownApp: String? = nil, lookOnly: Bool = false) {
        self.id = id; self.name = name; self.url = url; self.spoken = spoken; self.standing = standing; self.keyHelp = keyHelp
        self.signIn = signIn; self.ownApp = ownApp; self.lookOnly = lookOnly
    }

    private static func browser(_ id: String, _ name: String, _ address: String, spoken: [String]? = nil, ownApp: String? = nil,
                                lookOnly: Bool = false) -> ConnectionService {
        ConnectionService(id: id, name: name, url: URL(string: address), spoken: spoken ?? [name.lowercased()], standing: .ready, signIn: true,
                          ownApp: ownApp, lookOnly: lookOnly)
    }

    /// Answers without any sign-in.
    private static func open(_ id: String, _ name: String, _ address: String, spoken: [String], lookOnly: Bool = false) -> ConnectionService {
        ConnectionService(id: id, name: name, url: URL(string: address), spoken: spoken, standing: .ready, lookOnly: lookOnly)
    }

    private static let googleApp = "In console.cloud.google.com, APIs & Services, Credentials: make an OAuth client of type Web application. Add the return address shown below, then paste its Client ID and secret here."

    private static func later(_ id: String, _ name: String) -> ConnectionService {
        ConnectionService(id: id, name: name, url: nil, spoken: [], standing: .notYet)
    }

    public static let all: [ConnectionService] = [
        ConnectionService(id: "huggingface", name: "Hugging Face", url: URL(string: "https://huggingface.co/mcp"),
                          spoken: ["hugging face", "huggingface", "hugging-face"], standing: .ready),
        // Addresses and key rules are from each maker's own pages (6 Dec 2026). Read-only where the service allows it.
        ConnectionService(id: "airtable", name: "Airtable", url: URL(string: "https://mcp.airtable.com/mcp"),
                          spoken: ["airtable"], standing: .ready,
                          keyHelp: "A personal access token from airtable.com/create/tokens. For look-ups only, tick just the read permissions."),
        ConnectionService(id: "supabase", name: "Supabase", url: URL(string: "https://mcp.supabase.com/mcp?read_only=true"),
                          spoken: ["supabase"], standing: .ready,
                          keyHelp: "An access token from supabase.com/dashboard/account/tokens. Almost Human asks Supabase for read-only use, so it can look but not change."),
        ConnectionService(id: "intercom", name: "Intercom", url: URL(string: "https://mcp.intercom.com/mcp"),
                          spoken: ["intercom"], standing: .ready,
                          keyHelp: "An access token from your Intercom app, with read permissions only. US-hosted workspaces only for now."),
        // Sign in with the browser. Each address answered with the standard sign-in challenge (6 Dec 2026).
        // Swiggy's own food server (mcp.swiggy.com/builders, checked 11 Dec 2026). Orders follow SwiggyRules.
        browser("swiggy", "Swiggy", "https://mcp.swiggy.com/food",
                spoken: ["swiggy", "order food", "food order", "order some food", "order me food", "food delivery"]),
        browser("netlify", "Netlify", "https://mcp.netlify.com/mcp"),
        browser("dropbox", "Dropbox", "https://mcp.dropbox.com/mcp"),
        browser("sentry", "Sentry", "https://mcp.sentry.dev/mcp"),
        browser("canva", "Canva", "https://mcp.canva.com/mcp"),
        browser("cloudflare", "Cloudflare", "https://mcp.cloudflare.com/mcp"),
        browser("notion", "Notion", "https://mcp.notion.com/mcp"),
        browser("vercel", "Vercel", "https://mcp.vercel.com"),
        browser("atlassian", "Jira / Confluence", "https://mcp.atlassian.com/v1/mcp", spoken: ["jira", "confluence", "atlassian"]),
        // These won't register Almost Human by themselves: the owner makes an app on the service's site and gives its App ID.
        browser("asana", "Asana", "https://mcp.asana.com/v2/mcp",
                ownApp: "Make an app at app.asana.com/0/my-apps. Under its return addresses add the one shown below, then paste its Client ID and secret here."),
        browser("googledrive", "Google Drive", "https://drivemcp.googleapis.com/mcp/v1", spoken: ["google drive", "googledrive"],
                ownApp: googleApp),
        browser("slack", "Slack", "https://mcp.slack.com/mcp",
                ownApp: "Make an app at api.slack.com/apps and add the return address shown below, then paste its Client ID and secret here. Slack may refuse a return address that isn't https."),
        // Added 13 Dec 2026. Each address answered with the standard sign-in challenge that day; none signed in to yet.
        // Names that are also everyday words need a second word, so ordinary talk doesn't wake them.
        browser("zomato", "Zomato", "https://mcp-server.zomato.com/mcp", lookOnly: true),
        browser("instamart", "Swiggy Instamart", "https://mcp.swiggy.com/im", spoken: ["instamart"], lookOnly: true),
        browser("dineout", "Swiggy Dineout", "https://mcp.swiggy.com/dineout", spoken: ["dineout"], lookOnly: true),
        browser("zepto", "Zepto", "https://mcp.zepto.co.in/mcp", lookOnly: true),
        browser("bigbasket", "BigBasket", "https://mcp.bigbasket.com/mcp", spoken: ["bigbasket", "big basket"], lookOnly: true),
        browser("stripe", "Stripe", "https://mcp.stripe.com", lookOnly: true),
        browser("paypal", "PayPal", "https://mcp.paypal.com/mcp", lookOnly: true),
        browser("razorpay", "Razorpay", "https://mcp.razorpay.com/mcp", lookOnly: true),
        browser("square", "Square", "https://mcp.squareup.com/mcp", spoken: ["square account", "square sales", "squareup"], lookOnly: true),
        browser("cal", "Cal.com", "https://mcp.cal.com/mcp", spoken: ["cal.com"], lookOnly: true),
        browser("calendly", "Calendly", "https://mcp.calendly.com", lookOnly: true),
        browser("linear", "Linear", "https://mcp.linear.app/mcp", spoken: ["linear app", "in linear", "linear issue", "linear issues"]),
        browser("monday", "monday.com", "https://mcp.monday.com/mcp", spoken: ["monday.com", "monday board", "monday boards"]),
        browser("clickup", "ClickUp", "https://mcp.clickup.com/mcp", spoken: ["clickup", "click up"]),
        browser("todoist", "Todoist", "https://ai.todoist.net/mcp"),
        browser("miro", "Miro", "https://mcp.miro.com/"),
        browser("gamma", "Gamma", "https://mcp.gamma.app/mcp", spoken: ["gamma app", "in gamma"]),
        browser("fireflies", "Fireflies", "https://api.fireflies.ai/mcp", spoken: ["fireflies meeting", "fireflies.ai", "in fireflies"]),
        browser("granola", "Granola", "https://mcp.granola.ai/mcp", spoken: ["granola notes", "in granola"]),
        browser("attio", "Attio", "https://mcp.attio.com/mcp"),
        browser("gitlab", "GitLab", "https://gitlab.com/api/v4/mcp"),
        browser("webflow", "Webflow", "https://mcp.webflow.com/mcp"),
        browser("wix", "Wix", "https://mcp.wix.com/mcp", spoken: ["wix site", "wix website", "in wix"]),
        browser("neon", "Neon", "https://mcp.neon.tech/mcp", spoken: ["neon database", "neon project", "neon db"]),
        browser("posthog", "PostHog", "https://mcp.posthog.com/mcp"),
        browser("mixpanel", "Mixpanel", "https://mcp.mixpanel.com/mcp"),
        browser("amplitude", "Amplitude", "https://mcp.amplitude.com/mcp", spoken: ["in amplitude", "amplitude analytics"]),
        browser("apify", "Apify", "https://mcp.apify.com"),
        browser("tavily", "Tavily", "https://mcp.tavily.com/mcp"),
        ConnectionService(id: "github", name: "GitHub", url: URL(string: "https://api.githubcopilot.com/mcp/"), spoken: ["github"], standing: .ready,
                          keyHelp: "A personal access token from github.com/settings/tokens. For look-ups only, give it read permissions."),
        browser("hubspot", "HubSpot", "https://mcp.hubspot.com",
                ownApp: "Make an app in your HubSpot developer account and add the return address shown below, then paste its Client ID and secret here."),
        browser("gmail", "Gmail", "https://gmailmcp.googleapis.com/mcp/v1", ownApp: googleApp),
        browser("googlecalendar", "Google Calendar", "https://calendarmcp.googleapis.com/mcp/v1", spoken: ["google calendar"], ownApp: googleApp),
        open("deepwiki", "DeepWiki", "https://mcp.deepwiki.com/mcp", spoken: ["deepwiki", "deep wiki"]),
        open("context7", "Context7", "https://mcp.context7.com/mcp", spoken: ["context7", "context 7"]),
        open("exa", "Exa", "https://mcp.exa.ai/mcp", spoken: ["exa search", "in exa", "exa.ai"]),
        open("firecrawl", "Firecrawl", "https://mcp.firecrawl.dev/v2/mcp", spoken: ["firecrawl"]),
        open("kiwi", "Kiwi.com flights", "https://mcp.kiwi.com", spoken: ["kiwi.com", "kiwi flights"]),
        later("homeassistant", "Home Assistant"), later("zapier", "Zapier"),
        ConnectionService(id: "box", name: "Box", url: nil, spoken: [], standing: .cannot("Box doesn't let apps sign themselves in.")),
        ConnectionService(id: "figma", name: "Figma", url: nil, spoken: [], standing: .cannot("Figma only lets apps it has approved connect.")),
    ]

    /// The ids of the services these words name.
    public static func named(in words: String) -> [String] { named(in: words, among: all) }

    static func named(in words: String, among list: [ConnectionService]) -> [String] {
        list.filter { s in
            s.spoken.contains { words.range(of: "\\b\(NSRegularExpression.escapedPattern(for: $0))\\b", options: [.regularExpression, .caseInsensitive]) != nil }
        }.map(\.id)
    }
}
