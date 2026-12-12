import AppKit
import ApplicationServices
import AlmostHumanCore

/// For app watches (the owner allowed it, 2026-12-11): when a watched app is running but its window was closed, its
/// window is brought back without bringing the app forward and put straight into the Dock, so it can be read.
/// Nothing inside the app is touched. An app that isn't running is never started.
public enum DockWindow {
    /// The running app whose name matches, unless it is one her hands must never touch.
    @MainActor static func running(_ name: String) -> NSRunningApplication? {
        let t = AppName.key(name)
        guard !t.isEmpty else { return nil }
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        guard let a = apps.first(where: { AppName.key($0.localizedName) == t }) ?? apps.first(where: { AppName.key($0.localizedName).hasPrefix(t) }),
              !HandsTools.blocksApp(bundleID: a.bundleIdentifier, name: a.localizedName) else { return nil }
        return a
    }

    /// True once the app has a window again, minimized in the Dock.
    public static func restore(_ name: String) async -> Bool {
        guard AXIsProcessTrusted(), let (pid, url) = await MainActor.run(body: { () -> (pid_t, URL)? in
            guard let a = running(name), let url = a.bundleURL else { return nil }
            return (a.processIdentifier, url)
        }) else { return false }
        let c = NSWorkspace.OpenConfiguration()
        c.activates = false
        c.addsToRecentItems = false
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: c)
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        for _ in 0..<20 {
            try? await Task.sleep(for: .milliseconds(250))
            var list: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &list) == .success,
                  let windows = list as? [AXUIElement], !windows.isEmpty else { continue }
            for w in windows { AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanTrue) }
            return true
        }
        return false
    }
}

/// The unread number on an app's Dock icon ("3"), read from the Dock in one quick look. Nil when the app has no badge.
public enum DockBadge {
    public static func label(_ name: String) -> String? {
        guard AXIsProcessTrusted(),
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.5)
        let want = AppName.key(name)
        for list in children(app) {
            for item in children(list) {
                guard AppName.key(string(item, kAXTitleAttribute)) == want else { continue }
                let badge = string(item, "AXStatusLabel")
                return badge.isEmpty ? nil : badge
            }
        }
        return nil
    }

    static func children(_ e: AXUIElement) -> [AXUIElement] {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &v) == .success else { return [] }
        return v as? [AXUIElement] ?? []
    }

    static func string(_ e: AXUIElement, _ attr: String) -> String {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, attr as CFString, &v) == .success else { return "" }
        return v as? String ?? ""
    }
}
