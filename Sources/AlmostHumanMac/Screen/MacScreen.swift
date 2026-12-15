import AppKit
import AlmostHumanCore
import ScreenCaptureKit

public struct ScreenError: LocalizedError {
    public let errorDescription: String?
}

/// Screenshots with ScreenCaptureKit. Almost Human's own windows are never in the picture.
public struct MacScreen: ScreenSource {
    public init() {}

    public func frontApp() async -> String? {
        await MainActor.run { NSWorkspace.shared.frontmostApplication?.localizedName }
    }

    public func capture(_ target: String) async throws -> (image: Data, description: String) {
        let content: SCShareableContent
        do { content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) }
        catch { throw ScreenError(errorDescription: "Screen Recording permission is off for Almost Human. Turn it on in System Settings, Privacy & Security, Screen Recording.") }

        let me = getpid()
        let t = target.trimmingCharacters(in: .whitespaces).lowercased()
        let filter: SCContentFilter, frame: CGRect, label: String

        if t == "screen" {
            // The display the mouse is on.
            let id: CGDirectDisplayID? = await MainActor.run {
                let mouse = NSEvent.mouseLocation
                let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
                return (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            }
            let display = content.displays.first { $0.displayID == id } ?? content.displays.first
            guard let display else { throw ScreenError(errorDescription: "I can't find a screen to look at.") }
            filter = SCContentFilter(display: display, excludingApplications: content.applications.filter { $0.processID == me }, exceptingWindows: [])
            frame = display.frame; label = "The whole screen"
        } else {
            let pid: pid_t?
            if t.isEmpty || t == "front" {
                pid = await MainActor.run { NSWorkspace.shared.frontmostApplication?.processIdentifier }
            } else {
                pid = content.applications.first { AppName.key($0.applicationName).hasPrefix(AppName.key(t)) }?.processID
            }
            guard let pid, pid != me else { throw ScreenError(errorDescription: "I can't see a window for \(target) on screen.") }
            let windows = content.windows.filter { $0.owningApplication?.processID == pid && $0.windowLayer == 0 && $0.frame.width > 80 && $0.frame.height > 60 }
            guard let window = windows.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else {
                throw ScreenError(errorDescription: "I can't see a window for \(target) on screen.")
            }
            filter = SCContentFilter(desktopIndependentWindow: window)
            frame = window.frame
            let app = window.owningApplication?.applicationName ?? target
            label = window.title.map { $0.isEmpty ? app : "\(app) — \($0)" } ?? app
        }

        let config = SCStreamConfiguration()
        let scale = await MainActor.run { NSScreen.main?.backingScaleFactor ?? 2 }
        config.width = Int(frame.width * scale)
        config.height = Int(frame.height * scale)
        config.showsCursor = false
        let image: CGImage
        do { image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) }
        catch { throw ScreenError(errorDescription: "I couldn't take the screenshot: \(error.localizedDescription)") }
        guard let jpeg = ImageScaler.jpeg(image) else { throw ScreenError(errorDescription: "I couldn't encode the screenshot.") }
        return (jpeg, "\(label) (\(Int(frame.width))×\(Int(frame.height)))")
    }
}

/// Opens things with NSWorkspace. Only web links, mailto, existing files and folders, and apps.
public struct MacOpener: Opener {
    public init() {}

    public func open(_ target: String, in app: String?) async throws -> String {
        let t = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { throw ScreenError(errorDescription: "Open what?") }
        let appURL = app.flatMap(Self.findApp)
        if app != nil, appURL == nil { throw ScreenError(errorDescription: "I can't find an app called \(app!).") }

        if let url = Self.webURL(t) {
            try await openURL(url, with: appURL)
            return "Opened \(url.host ?? url.absoluteString)\(app.map { " in \($0)" } ?? "")."
        }
        let place = Self.place(t, home: NSHomeDirectory())
        let path = place ?? (t as NSString).expandingTildeInPath
        if place != nil || t.hasPrefix("/") || t.hasPrefix("~"), FileManager.default.fileExists(atPath: path) {
            // A folder opens in Finder straight away; asking the Mac to "open" an iCloud folder could hang (owner's log, 2026-12-15).
            var dir: ObjCBool = false
            let isFolder = FileManager.default.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
            if !(isFolder && place != nil), let why = Self.refusal(path: path, home: NSHomeDirectory()) { throw ScreenError(errorDescription: why) }
            try await openURL(URL(fileURLWithPath: path), with: appURL ?? (isFolder ? Self.findApp("Finder") : nil))
            return "Opened \(place != nil ? t : (path as NSString).lastPathComponent)."
        }
        guard let found = Self.findApp(t) else {
            // A web app with no Mac app ("open Gmail") opens its site, instead of failing and costing a round trip.
            if let site = Self.webApp(t) {
                try await openURL(site, with: appURL)
                return "Opened \(site.host ?? t) in the browser."
            }
            throw ScreenError(errorDescription: "I can't find an app, file or website called \(t).")
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: found, configuration: config)
        return "Opened \(found.deletingPathExtension().lastPathComponent)."
    }

    private func openURL(_ url: URL, with app: URL?) async throws {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        if let app {
            _ = try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: config)
        } else {
            let ok = await MainActor.run { NSWorkspace.shared.open(url) }
            if !ok { throw ScreenError(errorDescription: "macOS couldn't open \(url.absoluteString).") }
        }
    }

    /// A web or mail address, with https added to bare domains. Other schemes are refused.
    static func webURL(_ t: String) -> URL? {
        let lower = t.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("mailto:") { return URL(string: t) }
        if !t.contains(" "), !t.hasPrefix("/"), !t.hasPrefix("~"), t.range(of: #"^[a-z0-9-]+(\.[a-z0-9-]+)+(/\S*)?$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return URL(string: "https://\(t)")
        }
        return nil
    }

    private static let programs: Set<String> = ["command", "sh", "bash", "zsh", "tool", "pkg", "mpkg", "scpt", "applescript",
                                                "workflow", "terminal", "py", "rb", "pl", "jar", "dmg", "action", "osax"]

    /// Why a file path must not be opened: secrets (the same rules as reading) and programs or installers.
    static func refusal(path: String, home: String) -> String? {
        if case .block(let reason) = PathRules.check(path, mode: .read, home: home).verdict { return reason }
        if programs.contains((path as NSString).pathExtension.lowercased()) {
            return "I don't open scripts, programs or installers from files. Open that one yourself if you trust it."
        }
        return nil
    }

    /// Well-known web apps people name like apps. Only used when no Mac app has that name.
    static func webApp(_ name: String) -> URL? {
        var n = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        for w in ["my ", "the "] where n.hasPrefix(w) { n = String(n.dropFirst(w.count)) }
        let sites: [String: String] = [
            "gmail": "mail.google.com", "google mail": "mail.google.com", "youtube": "www.youtube.com",
            "google docs": "docs.google.com", "google sheets": "sheets.google.com", "google slides": "slides.google.com",
            "google drive": "drive.google.com", "google calendar": "calendar.google.com", "google maps": "maps.google.com",
            "google": "www.google.com", "gemini": "gemini.google.com", "whatsapp": "web.whatsapp.com",
            "whatsapp web": "web.whatsapp.com", "outlook": "outlook.live.com", "chatgpt": "chatgpt.com", "claude": "claude.ai",
            "instagram": "www.instagram.com", "facebook": "www.facebook.com", "twitter": "x.com", "x": "x.com",
            "linkedin": "www.linkedin.com", "reddit": "www.reddit.com", "github": "github.com", "netflix": "www.netflix.com",
            "amazon": "www.amazon.com", "spotify": "open.spotify.com", "notion": "www.notion.so", "canva": "www.canva.com",
            "figma": "www.figma.com", "wikipedia": "www.wikipedia.org", "translate": "translate.google.com",
            "google translate": "translate.google.com", "meet": "meet.google.com", "google meet": "meet.google.com",
        ]
        return sites[n].flatMap { URL(string: "https://\($0)") }
    }

    /// Places everyone calls by name: iCloud Drive and the usual folders.
    static func place(_ name: String, home: String) -> String? {
        var n = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        for w in ["my ", "the "] where n.hasPrefix(w) { n = String(n.dropFirst(w.count)) }
        if n.hasSuffix(" folder") { n = String(n.dropLast(7)) }
        switch n {
        case "icloud", "icloud drive", "i cloud", "i cloud drive": return home + "/Library/Mobile Documents/com~apple~CloudDocs"
        case "desktop", "downloads", "documents", "pictures", "music", "movies": return home + "/" + n.capitalized
        case "home": return home
        default: return nil
        }
    }

    static func findApp(_ name: String) -> URL? {
        let n = name.lowercased().replacingOccurrences(of: ".app", with: "")
        let dirs = ["/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities",
                    NSHomeDirectory() + "/Applications", "/System/Library/CoreServices"]
        for dir in dirs {
            guard let items = try? FileManager.default.contentsOfDirectory(atPath: dir) else { continue }
            if let hit = items.first(where: { $0.lowercased() == n + ".app" }) { return URL(fileURLWithPath: dir).appendingPathComponent(hit) }
        }
        for dir in dirs {
            guard let items = try? FileManager.default.contentsOfDirectory(atPath: dir) else { continue }
            if let hit = items.first(where: { $0.lowercased().hasSuffix(".app") && $0.lowercased().hasPrefix(n) }) {
                return URL(fileURLWithPath: dir).appendingPathComponent(hit)
            }
        }
        return nil
    }
}
