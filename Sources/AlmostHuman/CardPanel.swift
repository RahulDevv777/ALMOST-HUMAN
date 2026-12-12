import AppKit
import SwiftUI
import AlmostHumanCore

/// The one card, in its own window beside the bubble. It never takes the keyboard from the app in front.
@MainActor
final class CardPanel: CardShower {
    /// Almost Human's bubble, so the card sits beside it.
    weak var bubble: NSWindow?
    /// Her persona's look, for the Ink colour.
    private var panel: OverlayPanel?
    /// Tells whether a card is up, so the orb comes down for it.
    var shown: @MainActor (Bool) -> Void = { _ in }

    func show(_ card: Card) async -> Bool {
        hide()
        let mouse = NSEvent.mouseLocation
        let beside = bubble.flatMap { $0.isVisible ? $0.frame : nil }
        guard let screen = (beside.flatMap { b in NSScreen.screens.first { $0.frame.intersects(b) } }
                            ?? NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main)?.visibleFrame else { return false }
        func window(scrolling: CGFloat?) -> OverlayPanel {
            OverlayPanel(content: InkCardView(card: card, style: InkStyle.standard, scrollHeight: scrolling) { [weak self] in self?.hide() })
        }
        var p = window(scrolling: nil)
        guard var size = p.contentView?.fittingSize, size.width > 0, size.height > 0 else { return false }
        // Taller than the screen: the title and ✕ stay put and the rest scrolls.
        if size.height > screen.height - 16 {
            p = window(scrolling: screen.height - 140)
            guard let fitted = p.contentView?.fittingSize, fitted.height > 0, fitted.height <= screen.height - 16 else { return false }
            size = fitted
        }
        p.becomesKeyOnlyIfNeeded = true
        // Left of the bubble (or where it would be), kept wholly on that screen.
        let right = beside?.minX ?? screen.maxX - 426
        let x = max(screen.minX + 8, min(right - size.width, screen.maxX - size.width - 8))
        let y = max(screen.minY + 8, min(beside.map { $0.minY + 8 } ?? screen.minY + 24, screen.maxY - size.height - 8))
        p.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        p.orderFrontRegardless()
        panel = p
        shown(true)
        return true
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
        shown(false)
    }
}
