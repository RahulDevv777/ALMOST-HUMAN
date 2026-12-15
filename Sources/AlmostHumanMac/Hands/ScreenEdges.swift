import AppKit
import ApplicationServices
import AlmostHumanCore

/// Something on screen outside every app window: a menu-bar icon (Wi-Fi, battery, sound, the clock) or a Dock icon.
public struct EdgeItem: Sendable, Equatable {
    public let place: String   // "menu bar" or "Dock"
    public let text: String
    public let frame: CGRect
    public init(place: String, text: String, frame: CGRect) { self.place = place; self.text = text; self.frame = frame }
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
        let named = items.filter { !key($0.text).isEmpty }
        if let same = named.first(where: { key($0.text) == w }) { return same }
        return named.filter { key($0.text).contains(w) || w.contains(key($0.text)) }
            .min { abs(key($0.text).count - w.count) < abs(key($1.text).count - w.count) }
    }
}

/// The real menu bar and Dock, read through Accessibility.
public struct MacScreenEdges: ScreenEdges {
    public init() {}

    public func items() async -> [EdgeItem] {
        let apps = await MainActor.run {
            NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy != .prohibited && $0.processIdentifier != getpid() }
                .map { ($0.processIdentifier, $0.bundleIdentifier ?? "") }
        }
        return await Task.detached { Self.read(apps) }.value
    }

    private static func read(_ apps: [(pid_t, String)]) -> [EdgeItem] {
        guard AXIsProcessTrusted() else { return [] }
        var out: [EdgeItem] = []
        for (pid, bundle) in apps {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.25)
            if let bar = attr(app, "AXExtrasMenuBar") {
                for item in children(bar as! AXUIElement) { add(item, "menu bar", to: &out) }
            }
            if bundle == "com.apple.dock" {
                for list in children(app) { for item in children(list) { add(item, "Dock", to: &out) } }
            }
        }
        return out
    }

    private static func add(_ e: AXUIElement, _ place: String, to out: inout [EdgeItem]) {
        let words = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute].lazy
            .compactMap { attr(e, $0) as? String }.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            ?? (attr(e, kAXIdentifierAttribute) as? String)?.split(separator: ".").last.map(String.init)
        guard let words, let frame = frame(e), frame.width > 0, frame.height > 0 else { return }
        out.append(EdgeItem(place: place, text: words.replacingOccurrences(of: "\u{2011}", with: "-"), frame: frame))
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
