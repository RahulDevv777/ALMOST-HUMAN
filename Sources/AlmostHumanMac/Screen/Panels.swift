import AppKit

public enum Panels {
    /// Every desktop, and over full-screen apps. Not `.stationary`: with it, macOS leaves a panel on one desktop after
    /// the owner leaves a full-screen app (reproduced 2026-12-12).
    public static let everywhere: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
}
