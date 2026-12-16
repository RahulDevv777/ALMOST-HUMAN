import CoreGraphics
import Foundation
import AlmostHumanCore

/// Draws the ring. `show` is false when it could not be drawn where it can be seen.
public protocol RingShower: Sendable {
    /// `rect` is in screen points measured from the top left of the main screen, as Accessibility reports it.
    func show(_ rect: CGRect, over app: String) async -> Bool
}

/// Where a ring goes, and whether something else is on top of that spot.
public enum RingPlace {
    /// AppKit measures from the bottom of the main screen; Accessibility from its top.
    public static func cocoa(_ r: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }

    /// `windows` runs front to back, in Accessibility coordinates. Only ordinary and floating windows are passed in.
    public static func covered(_ r: CGRect, app: String, windows: [(owner: String, frame: CGRect)]) -> Bool {
        let middle = CGPoint(x: r.midX, y: r.midY)
        guard let top = windows.first(where: { $0.frame.contains(middle) && AppName.key($0.owner) != "almost human" }) else { return false }
        return AppName.key(top.owner) != AppName.key(app)
    }
}

/// Which rings belong together: those drawn within a few seconds of each other (one request pointing at several things).
public enum RingGroup {
    public static let window: TimeInterval = 3
    public static func stale(drawnAt: Date, now: Date) -> Bool { now.timeIntervalSince(drawnAt) > window }
}

/// Almost Human's `point` tool: rings one control on the real screen. It only looks and draws.
public enum PointTool {
    public static func make(driver: AppDriver, ring: RingShower, edges: ScreenEdges? = nil, note: (@Sendable (String) async -> Void)? = nil) -> ToolSpec {
        /// A menu-bar or Dock icon, outside every app window (2026-12-16: the Wi-Fi icon couldn't be pointed at).
        @Sendable func onEdge(_ words: String) async -> ToolResult? {
            guard let edges else { return nil }
            let items = await edges.items()
            guard let item = EdgeMatch.best(words, in: items) else {
                await note?("point: nothing fits in the menu bar or Dock (" + EdgeMatch.seen(items) + "; " + MacScreenEdges.lastAgentNote + ")")
                return nil
            }
            guard await ring.show(item.frame, over: item.place) else {
                return .failed("That icon is off screen or hidden, so I drew nothing. Tell the owner; don't click or move anything.")
            }
            return .ok("I've drawn a ring round the \(item.text) icon in the \(item.place). Say in one line what it is.")
        }
        return ToolSpec(
            declaration: ToolDeclaration(
                name: "point",
                description: "Show the owner where one button, link, field, menu or icon is, by drawing a ring round it on their screen. Use it when they ask where something is or to be shown how to do something: don't just describe where it is. It also finds menu-bar icons (Wi-Fi, battery, sound, Bluetooth, the clock) and Dock icons: target \"menu bar\" or \"Dock\". It never clicks. If it can't, say so; don't guess a place.",
                parameters: .object([
                    "text": .string("the visible words on the control"),
                    "target": .string("front (default), the name of the app in front, \"menu bar\" or \"Dock\""),
                    "beside": .string("words on another control close to the right one, when several are alike"),
                ], required: ["text"])),
            timeout: .seconds(20),
            classify: { a in HandsTools.isHandsOff(a["target"]?.stringValue) ? .blocked(HandsTools.offReason) : .observe },
            run: { a, _ in
                let words = a["text"]?.stringValue ?? ""
                // "Show me the search icon" was looked for in the menu bar only, while it was in the window in front
                // (2026-12-16): the edge first when asked, then the window in front, before saying it can't be seen.
                let edgeFirst = EdgeMatch.meansEdge(a["target"]?.stringValue)
                if edgeFirst, let r = await onEdge(words) { return r }
                let target = edgeFirst ? "front" : (a["target"]?.stringValue ?? "front")
                guard let w = try? await driver.window(target) else {
                    if edgeFirst { return .failed("I can't see an icon with those words in the menu bar, the Dock or the window in front, so I drew nothing. Tell the owner; don't guess.") }
                    _ = try await driver.window(target)
                    return .failed("I can't see that window.")
                }
                if HandsTools.isHandsOff(w.app) { return .failed(HandsTools.offReason) }
                guard AppName.key(await driver.frontApp()) == AppName.key(w.app) else {
                    return .failed("\(w.app) isn't in front, so I drew nothing. It has to be the app in front.")
                }
                let found = UITree.collect(from: w.root, inView: true).controls.map(\.0).filter { $0.frame != nil }
                var tied = TextMatch.top(words, in: found).tied
                var seen: [CGRect] = []
                tied = tied.filter { c in if seen.contains(c.frame!) { return false }; seen.append(c.frame!); return true }
                guard var chosen = tied.first else {
                    if !edgeFirst, let r = await onEdge(words) { return r }
                    return .failed("I can't see a button, link, field or menu with those words in that window, so I drew nothing. Tell the owner; don't click or open anything to look for it.")
                }
                if tied.count > 1 {
                    let beside = TextMatch.normal(a["beside"]?.stringValue ?? "")
                    let frames = beside.isEmpty ? [] : found.filter { TextMatch.normal($0.text).contains(beside) }.compactMap(\.frame)
                    guard !frames.isEmpty, let m = TextMatch.best(words, in: tied, nearFrames: frames) else {
                        return .failed("\(tied.count) things there have those words, so I drew nothing. Ask which one, or give words beside it.")
                    }
                    chosen = m.control
                }
                guard await ring.show(chosen.frame!, over: w.app) else {
                    return .failed("That spot is off screen or covered by something else, so I drew nothing. Tell the owner; don't click or move anything.")
                }
                return .ok("I've drawn a ring round the \(chosen.role.dropFirst(2).lowercased()) \"\(chosen.text)\" in \(w.app). Say in one line what it is; if it isn't what they asked for, say so and ask what they meant.")
            })
    }
}
