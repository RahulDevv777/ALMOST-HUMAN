import AppKit
import ApplicationServices
import AlmostHumanCore

/// Reads the app in front for focus mode, and in a known browser the page's site and window title.
public enum FrontPage {
    static let browsers: Set<String> = ["com.apple.safari", "com.apple.safaritechnologypreview", "com.google.chrome",
                                        "com.microsoft.edgemac", "com.brave.browser", "company.thebrowser.browser",
                                        "org.mozilla.firefox"]

    /// nil: Almost Human herself is in front, or nothing is.
    public static func read() async -> FocusFront? {
        let front: (pid_t, String, String?)? = await MainActor.run {
            guard let a = NSWorkspace.shared.frontmostApplication, let name = a.localizedName,
                  a.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
            return (a.processIdentifier, name, a.bundleIdentifier)
        }
        guard let (pid, name, bundle) = front else { return nil }
        // Only a known browser's window is looked into; a password app is never one, and is checked all the same.
        guard let bundle, browsers.contains(bundle.lowercased()), !HandsTools.blocksApp(bundleID: bundle, name: name),
              AXIsProcessTrusted() else { return FocusFront(app: name) }
        // Off the main thread: a busy browser may be slow to answer.
        return await Task.detached { page(pid: pid, app: name) }.value
    }

    private static func page(pid: pid_t, app: String) -> FocusFront {
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.5)
        guard let window = element(root, kAXFocusedWindowAttribute) else { return FocusFront(app: app, isBrowser: true) }
        let title = value(window, kAXTitleAttribute) as? String
        var queue = [window], next = 0, bar: String?
        let end = Date().addingTimeInterval(1.5)
        while next < queue.count, next < 400, Date() < end {
            let el = queue[next]; next += 1
            let role = value(el, kAXRoleAttribute) as? String
            if role == "AXWebArea" {
                if let host = value(el, "AXURL").flatMap({ $0 as? URL })?.host { return FocusFront(app: app, isBrowser: true, host: host, title: title) }
                continue    // The page's own contents are never read.
            }
            // Chrome gives no page address this way, so its address bar is read instead.
            if role == kAXTextFieldRole, bar == nil,
               [kAXDescriptionAttribute, kAXTitleAttribute].contains(where: { (value(el, $0) as? String)?.lowercased().contains("address") == true }) {
                bar = (value(el, kAXValueAttribute) as? String).flatMap { FocusFront.host(addressBar: $0) }
            }
            queue += (value(el, kAXChildrenAttribute) as? [AXUIElement]) ?? []
        }
        return FocusFront(app: app, isBrowser: true, host: bar, title: title)
    }

    private static func value(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        AXUIElementSetMessagingTimeout(el, 0.5)
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
    }

    private static func element(_ el: AXUIElement, _ name: String) -> AXUIElement? {
        guard let v = value(el, name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }
}
