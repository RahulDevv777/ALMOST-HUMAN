import AppKit

public enum Panels {
    /// Every desktop, and over full-screen apps. Not `.stationary`: with it, macOS leaves a panel on one desktop after
    /// the owner leaves a full-screen app (reproduced 2026-12-12).
    public static let everywhere: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

    /// The pill also stays put when a click on the desktop sweeps windows away (2026-12-14). With `.stationary` macOS can
    /// lose a window around full screen, so whoever uses this must check `isOnScreen` and make a new window (2026-12-15).
    public static let pinned = everywhere.union(.stationary)

    /// What the window server says, not what AppKit believes: a lost window still calls itself visible.
    @MainActor public static func isOnScreen(_ window: NSWindow) -> Bool {
        guard window.windowNumber > 0 else { return false }
        let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(window.windowNumber)) as? [[String: Any]]
        return info?.first?[kCGWindowIsOnscreen as String] as? Bool ?? false
    }
}
