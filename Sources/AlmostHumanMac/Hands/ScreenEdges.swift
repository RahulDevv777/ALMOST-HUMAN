import AppKit
import ApplicationServices
import AlmostHumanCore

/// Something on screen outside every app window: a menu-bar icon (Wi-Fi, battery, sound, the clock) or a Dock icon.
public struct EdgeItem: Sendable, Equatable {
    public let place: String   // "menu bar" or "Dock"
    public let text: String
    public let frame: CGRect
    /// Other names it answers to: its help text and macOS's own id ("wifi" from com.apple.menuextra.wifi).
    public let also: [String]
    /// Whether it belongs to macOS itself (Control Center, the menu bar's own icons, the Dock).
    public let apple: Bool
    public init(place: String, text: String, frame: CGRect, also: [String] = [], apple: Bool = false) {
        self.place = place; self.text = text; self.frame = frame; self.also = also; self.apple = apple
    }
}

/// Reads the menu-bar icons and the Dock. Only reads; nothing is pressed.
public protocol ScreenEdges: Sendable {
    func items() async -> [EdgeItem]
}

public enum EdgeMatch {
    /// Letters and digits only, so "wifi", "Wi-Fi" and macOS's "Wi‑Fi" (a non-breaking hyphen) are the same.
    static func key(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    /// The target names that mean "outside the app": the brain said "screen" for the Wi-Fi icon (2026-12-16).
    public static func meansEdge(_ target: String?) -> Bool {
        guard let t = target?.lowercased().trimmingCharacters(in: .whitespaces), !t.isEmpty else { return false }
        return ["screen", "menu bar", "menubar", "menu-bar", "top bar", "status bar", "dock", "desktop", "control center", "control centre"].contains(t)
    }

    /// The best item for the words: same name first, then one name holding the other. Nil when nothing fits.
    public static func best(_ words: String, in items: [EdgeItem]) -> EdgeItem? {
        let w = key(words.replacingOccurrences(of: #"(?i)\b(icon|button|symbol|logo|menu|in the menu bar|in the dock)\b"#, with: "", options: .regularExpression))
        guard !w.isEmpty else { return nil }
        func names(_ i: EdgeItem) -> [String] { ([i.text] + i.also).map(key).filter { !$0.isEmpty } }
        if let same = items.first(where: { names($0).contains(w) }) { return same }
        func gap(_ i: EdgeItem) -> Int { names(i).filter { $0.contains(w) || w.contains($0) }.map { abs($0.count - w.count) }.min() ?? .max }
        return items.filter { gap($0) != .max }.min { gap($0) < gap($1) }
    }

    /// For the log when nothing fits: how many icons were read, and the names of macOS's own (never other apps', which
    /// could say what someone has installed).
    public static func seen(_ items: [EdgeItem]) -> String {
        let bar = items.filter { $0.place == "menu bar" }
        let mine = bar.filter(\.apple).map { ([$0.text] + $0.also).joined(separator: "/") }
        return "\(bar.count) menu-bar icons, \(items.count - bar.count) in the Dock; macOS's own: " + (mine.isEmpty ? "none" : mine.joined(separator: ", "))
    }
}

/// The real menu bar and Dock, read through Accessibility.
public struct MacScreenEdges: ScreenEdges {
    public init() {}
    private static let lock = NSLock()
    nonisolated(unsafe) private static var agentNote = ""
    /// What the last read found in MenuBarAgent, for the log when nothing fits.
    public static var lastAgentNote: String { lock.withLock { agentNote } }

    public func items() async -> [EdgeItem] {
        let apps = await MainActor.run {
            NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy != .prohibited && $0.processIdentifier != getpid() }
                .map { ($0.processIdentifier, $0.bundleIdentifier ?? "") }
        }
        return await Task.detached { Self.read(apps) }.value
    }

    /// Where macOS keeps its own menu-bar icons.
    static let hosts: Set<String> = ["com.apple.MenuBarAgent", "com.apple.controlcenter", "com.apple.systemuiserver"]

    private static func read(_ apps: [(pid_t, String)]) -> [EdgeItem] {
        guard AXIsProcessTrusted() else { return [] }
        var out: [EdgeItem] = [], notes: [String] = []
        defer { lock.withLock { agentNote = notes.joined(separator: "; ") } }
        for (pid, bundle) in apps {
            let app = AXUIElementCreateApplication(pid)
            let apple = bundle.hasPrefix("com.apple.")
            // macOS's own icons get longer: Control Center may be slow to answer while busy.
            AXUIElementSetMessagingTimeout(app, apple ? 1.0 : 0.25)
            var extras: [AXUIElement] = []
            if let bar = attr(app, "AXExtrasMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID() { extras = children(bar as! AXUIElement) }
            if hosts.contains(bundle) {
                // macOS's own menu-bar icons (Wi-Fi, battery, sound, the clock). On macOS 27 they moved: MenuBarAgent
                // owns the bar, and Control Center's extras bar no longer held Wi-Fi, so she read only Siri and Spotlight
                // and couldn't point at Wi-Fi (2026-12-16, twice). Here every place they can be is searched: the extras
                // bar, the app's own children and its menu bar, a few levels down.
                var found = extras + menuItems(app, depth: 4)
                if let bar = attr(app, kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID() { found += menuItems(bar as! AXUIElement, depth: 3) }
                var kept = 0, frameless: [String] = []
                for item in found {
                    let id = (attr(item, kAXIdentifierAttribute) as? String) ?? ""
                    let before = out.count
                    add(item, "menu bar", apple: bundle != "com.apple.MenuBarAgent" || id.hasPrefix("com.apple."), to: &out)
                    let placed = frame(item).map { $0.width > 0 && $0.height > 0 } ?? false
                    if out.count > before { kept += 1 } else if !placed, id.hasPrefix("com.apple.") || bundle != "com.apple.MenuBarAgent" {
                        frameless.append(id.isEmpty ? ((attr(item, kAXDescriptionAttribute) as? String) ?? "?") : String(id.split(separator: ".").last ?? ""))
                    }
                }
                // For the activity log (NSLog lines vanish within hours): counts, roles and macOS's own names only.
                let short = bundle.split(separator: ".").last.map(String.init) ?? bundle
                let roles = children(app).compactMap { attr($0, kAXRoleAttribute) as? String }.prefix(6).joined(separator: ",")
                notes.append("\(short): \(extras.count) extras, \(found.count) found, \(kept) drawn" + (frameless.isEmpty ? "" : ", no place: \(frameless.prefix(8).joined(separator: ","))") + " [\(roles)]")
            } else {
                for item in extras { add(item, "menu bar", apple: apple, to: &out) }
            }
            if bundle == "com.apple.dock" {
                for list in children(app) { for item in children(list) { add(item, "Dock", apple: true, to: &out) } }
            }
        }
        return out
    }

    /// Menu-bar icons below `e`: items of a menu bar, or menu extras, a few levels down.
    static func menuItems(_ e: AXUIElement, depth: Int) -> [AXUIElement] {
        guard depth > 0 else { return [] }
        var out: [AXUIElement] = []
        for c in children(e) {
            let role = attr(c, kAXRoleAttribute) as? String, sub = attr(c, kAXSubroleAttribute) as? String
            if role == "AXMenuBarItem" || sub == "AXMenuExtra" { out.append(c) } else { out += menuItems(c, depth: depth - 1) }
        }
        return out
    }

    private static func add(_ e: AXUIElement, _ place: String, apple: Bool, to out: inout [EdgeItem]) {
        let clean = { (s: String) in s.replacingOccurrences(of: "\u{2011}", with: "-").trimmingCharacters(in: .whitespaces) }
        var names = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute].compactMap { attr(e, $0) as? String }.map(clean).filter { !$0.isEmpty }
        if let id = attr(e, kAXIdentifierAttribute) as? String, let last = id.split(separator: ".").last { names.append(String(last)) }
        guard let first = names.first, let frame = frame(e), frame.width > 0, frame.height > 0,
              !out.contains(where: { $0.frame == frame && $0.text == first }) else { return }
        out.append(EdgeItem(place: place, text: first, frame: frame, also: Array(names.dropFirst()), apple: apple))
    }

    private static func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    private static func children(_ e: AXUIElement) -> [AXUIElement] {
        (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    private static func frame(_ e: AXUIElement) -> CGRect? {
        guard let p = attr(e, kAXPositionAttribute), let s = attr(e, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &point)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        return CGRect(origin: point, size: size)
    }
}
