import CoreGraphics
import Foundation
import AlmostHumanCore

/// How Almost Human reaches into apps. `MacDriver` is the real one.
public protocol AppDriver: Sendable {
    func window(_ target: String) async throws -> (app: String, root: UINode)
    func bringToFront(_ app: String) async -> Bool
    /// The app in front right now.
    func frontApp() async -> String?
    /// The element that has the keyboard in this app, when macOS reports one.
    func focused(_ target: String) async -> UINode?
    func key(_ combo: String) async throws
    func type(_ text: String) async throws
    func scroll(_ direction: String, amount: Int, in frame: CGRect?) async throws
    func click(at point: CGPoint) async throws
    /// Where some words appear in the app's window, by reading the screenshot (Vision), in screen points.
    func findTextOnScreen(_ words: String, app: String) async throws -> (point: CGPoint, text: String)?
}

/// One thing to do in an app.
public struct Step: Sendable, Equatable {
    public enum Kind: String, Sendable, CaseIterable { case clickText = "click_text", fill, choose, scroll, key, type, clickAt = "click_at", wait }
    public var kind: Kind
    public var text: String?, field: String?, option: String?, near: String?, key: String?, direction: String?
    public var amount: Int?
    public var x: Double?, y: Double?, seconds: Double?

    public static func parse(_ v: JSONValue) -> Step? {
        guard let d = v["do"]?.stringValue, let kind = Kind(rawValue: d) else { return nil }
        return Step(kind: kind, text: v["text"]?.stringValue, field: v["field"]?.stringValue, option: v["option"]?.stringValue,
                    near: v["near"]?.stringValue, key: v["key"]?.stringValue, direction: v["direction"]?.stringValue,
                    amount: v["amount"]?.intValue, x: v["x"]?.doubleValue, y: v["y"]?.doubleValue, seconds: v["seconds"]?.doubleValue)
    }
}

/// A key press like "cmd+shift+a" or "return".
public struct KeyCombo: Sendable, Equatable {
    public let key: String
    public var cmd = false, shift = false, option = false, ctrl = false

    public static let keys: Set<String> = Set("abcdefghijklmnopqrstuvwxyz0123456789".map(String.init))
        .union(["return", "enter", "tab", "escape", "esc", "space", "delete", "backspace", "up", "down", "left", "right",
                "pageup", "pagedown", "home", "end"] + (1...12).map { "f\($0)" })
        // Punctuation, for shortcuts like cmd+[ (Back), cmd+] (Forward), cmd+, (Settings), cmd+= and cmd+- (zoom).
        .union(["[", "]", ",", ".", "-", "=", "/", ";", "'", "\\", "`"])

    /// Punctuation said as a word, and "+" (cmd++ zooms like cmd+=).
    static let named: [String: String] = ["leftbracket": "[", "rightbracket": "]", "comma": ",", "period": ".", "dot": ".",
                                           "minus": "-", "hyphen": "-", "equals": "=", "equal": "=", "plus": "=", "+": "=",
                                           "slash": "/", "semicolon": ";", "quote": "'", "apostrophe": "'", "backslash": "\\",
                                           "backtick": "`", "grave": "`"]

    public static func parse(_ s: String) -> KeyCombo? {
        var text = s.lowercased().replacingOccurrences(of: " ", with: "")
        if text.hasSuffix("++") { text = String(text.dropLast()) + "plus" }   // "cmd++"
        var parts = text.split(separator: "+").map(String.init)
        if text == "+" { parts = ["+"] }
        if let last = parts.last, let key = named[last] { parts[parts.count - 1] = key }
        guard let last = parts.last, keys.contains(last) else { return nil }
        var k = KeyCombo(key: last)
        for m in parts.dropLast() {
            switch m {
            case "cmd", "command": k.cmd = true
            case "shift": k.shift = true
            case "option", "opt", "alt": k.option = true
            case "ctrl", "control": k.ctrl = true
            default: return nil
            }
        }
        return k
    }
}

/// Shows the owner where her hand is about to work: set once by the app (owner, 2026-12-15: "it should be
/// aesthetically shown, everything what's happening"). Given the spot in Accessibility's screen points; it returns
/// once the marker has arrived there (a fifth of a second), so she clicks where the owner is looking.
public enum HandMarker {
    nonisolated(unsafe) public static var show: (@Sendable (CGRect) async -> Void)?
}

/// Runs a batch of steps in one app, reading the window fresh before each step, checking what it can,
/// and stopping at the first step that fails.
public struct StepRunner: Sendable {
    private let driver: AppDriver
    private let hand: (@Sendable (CGRect) async -> Void)?
    public init(driver: AppDriver, hand: (@Sendable (CGRect) async -> Void)? = HandMarker.show) { self.driver = driver; self.hand = hand }

    /// Moves the marker to where she is about to act.
    private func touch(_ r: CGRect?) async {
        guard let r, let hand, r.width.isFinite, r.height.isFinite else { return }
        await hand(r)
    }

    private func touch(_ p: CGPoint) async { await touch(CGRect(x: p.x - 8, y: p.y - 8, width: 16, height: 16)) }

    static let fieldRoles: Set<String> = ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"]
    static let pickerRoles: Set<String> = ["AXPopUpButton", "AXComboBox", "AXMenuButton"]

    /// The window, allowing about a second for one to appear (app still starting, or a new one just asked for).
    private func windowSoon(_ target: String) async throws -> (app: String, root: UINode) {
        for _ in 0..<5 {
            do { return try await driver.window(target) } catch is NoWindowError { try await Task.sleep(for: .milliseconds(200)) }
        }
        return try await driver.window(target)
    }

    private func textField(_ app: String) async -> UINode? {
        guard let n = await driver.focused(app), Self.fieldRoles.contains(n.role), n.subrole != "AXSecureTextField" else { return nil }
        return n
    }

    /// How often the text appears, ignoring case (apps capitalise on their own).
    static func times(_ text: String, in value: String?) -> Int {
        let want = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !want.isEmpty, let value else { return 0 }
        return value.lowercased().components(separatedBy: want).count - 1
    }

    /// cmd+q: the app quits.
    static func quits(_ combo: String) -> Bool {
        KeyCombo.parse(combo).map { $0.cmd && $0.key == "q" && !$0.shift && !$0.option && !$0.ctrl } ?? false
    }

    static func opensNew(_ combo: String) -> Bool {
        KeyCombo.parse(combo).map { $0.cmd && ["n", "t"].contains($0.key) } ?? false
    }

    /// `approvedRisky`: the owner already said yes to risky clicks for this batch. Without it, a step whose
    /// actual target turns out to be risky (words "Now" landing on "Buy Now") is refused.
    /// `rules`: set for a helper working on its own; checked on the app really found, and on what comes forward.
    public func run(_ steps: [Step], target: String, approvedRisky: Bool = false, allowSend: Bool = false, rules: HandRules? = nil) async -> ToolResult {
        var done: [String] = []
        var unverified = false
        var app = target
        var quit = false
        func finish(_ status: ToolStatus, _ problem: String?) async -> ToolResult {
            var lines = ["In \(app): " + (done.isEmpty ? "nothing done yet." : done.joined(separator: ", ") + ".")]
            if let problem { lines.append("Stopped: \(problem)") }
            // An app takes a moment to quit; read too soon it still showed its window, and she quit it again
            // (2026-12-16). Wait up to 2 s for it to go, and say so plainly.
            if quit, problem == nil {
                for _ in 0..<8 {
                    if (try? await driver.window(target)) == nil {
                        lines.append("\(app) has quit. It's closed now: nothing more to do.")
                        return ToolResult(status: status, text: lines.joined(separator: "\n"))
                    }
                    try? await Task.sleep(for: .milliseconds(250))
                }
                lines.append("\(app) hasn't closed yet: it may be asking something. Look at what it shows before pressing anything again.")
            }
            if let w = try? await driver.window(target) {
                let r = UITree.controls(from: w.root)
                lines.append("Now showing:\n" + UITree.describe(r.controls, text: r.text, truncated: r.truncated, maxTextChars: 3000))
            }
            return ToolResult(status: status, text: lines.joined(separator: "\n"))
        }

        for step in steps {
            if Task.isCancelled { return await finish(.failed, "stopped by the owner.") }
            let window: (app: String, root: UINode)
            do {
                window = try await windowSoon(target)
            } catch let none as NoWindowError where step.kind == .key || step.kind == .wait {
                // BUG-14: an app can open with no window; the key that makes one (or a pause) still runs.
                app = none.app
                if let why = rules?.refusal(step, app: app) { return await finish(.failed, why) }
                if step.kind == .wait {
                    try? await Task.sleep(for: .seconds(min(max(step.seconds ?? 1, 0), 5)))
                    done.append("waited")
                    continue
                }
                guard let combo = step.key, KeyCombo.parse(combo) != nil else { return await finish(.failed, "I don't know the key \"\(step.key ?? "")\".") }
                if HandsTools.isWhatsApp(app: app, title: nil), HandsTools.sendsByHand(step) { return await finish(.failed, HandsTools.whatsAppReason) }
                // Coming to the front re-checks that the app isn't off limits.
                guard await driver.bringToFront(app) else { return await finish(.failed, "\(app) isn't in front, so I didn't type or click there.") }
                if rules != nil, HandRules.presses(combo) { return await finish(.failed, "\(app) has no window, so I didn't press \(combo).") }
                do { try await driver.key(combo) } catch { return await finish(.failed, error.localizedDescription) }
                done.append("pressed \(combo)")
                if Self.quits(combo) { quit = true }
                continue
            } catch {
                return await finish(.failed, error.localizedDescription)
            }
            app = window.app
            if let why = rules?.refusal(step, app: app) { return await finish(.failed, why) }
            if rules != nil, step.kind != .wait, !(await driver.bringToFront(app)) { return await finish(.failed, "\(app) isn't in front, so I didn't work in it.") }
            // Checked on the app actually found (the target may have been "front"): no chat is sent by hand (BUG-15).
            if HandsTools.isWhatsApp(app: app, title: window.root.title), HandsTools.sendsByHand(step) {
                return await finish(.failed, HandsTools.whatsAppReason)
            }
            // Walking the window is the slow part of a step on a big app: only the steps that look for a control do it
            // (speed, 2026-12-15). A key, typing, scrolling, a wait or a click at a spot never needed the walk.
            let needsControls = step.kind == .clickText || step.kind == .fill || step.kind == .choose
            let found: (controls: [(UIControl, UINode)], text: [String], truncated: Bool) =
                needsControls ? UITree.collect(from: window.root) : ([], [], false)
            let nearFrames = step.near.flatMap { n in found.controls.filter { TextMatch.normal($0.0.text).contains(TextMatch.normal(n)) }.compactMap(\.0.frame) } ?? []
            func node(for c: UIControl) -> UINode? { found.controls.first { $0.0.id == c.id }?.1 }
            func needFront() async -> String? { await driver.bringToFront(app) ? nil : "\(app) isn't in front, so I didn't type or click there." }
            func riskyRefusal(_ actual: String) -> String? {
                if HandsTools.isWhatsApp(app: app, title: window.root.title), let k = RiskyLabels.kind(of: actual), HandsTools.sendWords.contains(k) {
                    return HandsTools.whatsAppReason
                }
                guard !approvedRisky, let kind = RiskyLabels.kind(of: actual) else { return nil }
                if allowSend && HandsTools.sendWords.contains(kind) { return nil }
                return "That would click \"\(actual)\", which needs your OK first. Ask again naming \"\(actual)\"."
            }

            do {
                switch step.kind {
                case .clickText:
                    guard let words = step.text, !words.isEmpty else { return await finish(.failed, "click_text needs text.") }
                    if let m = TextMatch.best(words, in: found.controls.map(\.0), nearFrames: nearFrames), let n = node(for: m.control) {
                        if let why = riskyRefusal(m.control.text) { return await finish(.failed, why) }
                        await touch(m.control.frame)
                        try n.press()
                        done.append("clicked \"\(m.control.text)\"" + (m.note.map { " (\($0))" } ?? ""))
                    } else if let hit = try await driver.findTextOnScreen(words, app: app) {
                        if let why = riskyRefusal(hit.text) { return await finish(.failed, why) }
                        if let why = await needFront() { return await finish(.failed, why) }
                        await touch(hit.point)
                        try await driver.click(at: hit.point)
                        done.append("clicked the words \"\(words)\" on screen")
                    } else {
                        return await finish(.failed, "I can't find \"\(words)\" in \(app).")
                    }
                case .fill:
                    guard let fieldWords = step.field, let text = step.text else { return await finish(.failed, "fill needs field and text.") }
                    let fields = found.controls.filter { Self.fieldRoles.contains($0.0.role) }
                    guard let m = TextMatch.best(fieldWords, in: fields.map(\.0)), let n = node(for: m.control) else {
                        return await finish(.failed, "I can't find a field called \"\(fieldWords)\" in \(app).")
                    }
                    if m.control.secure { return await finish(.failed, "That's a password field; type it yourself.") }
                    if let why = rules?.typingRefusal(app: app, field: n, root: window.root) { return await finish(.failed, why) }
                    await touch(m.control.frame)
                    try? n.focus()
                    try n.setValue(text)
                    if (n.value ?? "") == text {
                        done.append("filled \"\(m.control.text)\"")
                    } else {
                        unverified = true
                        done.append("tried to fill \"\(m.control.text)\" but couldn't read it back")
                    }
                case .choose:
                    guard let fieldWords = step.field, let option = step.option else { return await finish(.failed, "choose needs field and option.") }
                    let pickers = found.controls.filter { Self.pickerRoles.contains($0.0.role) }
                    guard let m = TextMatch.best(fieldWords, in: pickers.map(\.0)), let n = node(for: m.control) else {
                        return await finish(.failed, "I can't find a menu called \"\(fieldWords)\" in \(app).")
                    }
                    await touch(m.control.frame)
                    try n.press()
                    // Menus can take a moment to open: look in the menu itself for up to a second.
                    var picked: (UIControl, UINode)?
                    for _ in 0..<6 {
                        let items = UITree.collect(from: n).controls.filter { $0.0.role == "AXMenuItem" }
                        if let best = TextMatch.best(option, in: items.map(\.0)) { picked = items.first { $0.0.id == best.control.id }; break }
                        try await Task.sleep(for: .milliseconds(200))
                    }
                    guard let (item, itemNode) = picked else {
                        try? await driver.key("escape")
                        return await finish(.failed, "\"\(option)\" isn't in the \(m.control.text) menu.")
                    }
                    if let why = riskyRefusal(item.text) { try? await driver.key("escape"); return await finish(.failed, why) }
                    await touch(item.frame)
                    try itemNode.press()
                    done.append("chose \"\(item.text)\" in \"\(m.control.text)\"")
                case .scroll:
                    if let why = await needFront() { return await finish(.failed, why) }
                    try await driver.scroll(step.direction ?? "down", amount: max(1, min(step.amount ?? 5, 50)), in: window.root.frame)
                    done.append("scrolled \(step.direction ?? "down")")
                case .key:
                    guard let combo = step.key, KeyCombo.parse(combo) != nil else { return await finish(.failed, "I don't know the key \"\(step.key ?? "")\".") }
                    if let why = await needFront() { return await finish(.failed, why) }
                    // On its own, Return or Space only into text: anywhere else they press a button.
                    if rules != nil, HandRules.presses(combo), await textField(app) == nil {
                        return await finish(.failed, "The cursor isn't in a text box, so \(combo) could press a button. Click the text first, or click the button by its words.")
                    }
                    try await driver.key(combo)
                    // A new document or tab takes a moment to get the cursor; typing at once can hit the old one.
                    if Self.opensNew(combo) { try await Task.sleep(for: .milliseconds(700)) }
                    done.append("pressed \(combo)")
                    if Self.quits(combo) { quit = true }
                case .type:
                    guard let text = step.text else { return await finish(.failed, "type needs text.") }
                    if let why = await needFront() { return await finish(.failed, why) }
                    // BUG-37: a fresh TextEdit shows its Open window, with nowhere to type.
                    // shortcut: English names; another language falls through to "couldn't see them arrive".
                    var field = await textField(app)
                    if field == nil, window.root.title == "Open",
                       let new = UITree.collect(from: window.root).controls.first(where: { $0.0.role == "AXButton" && $0.0.text == "New Document" })?.1 {
                        try new.press()
                        done.append("pressed \"New Document\" in the Open window")
                    }
                    // A new window may still be coming; then check the words really landed.
                    for _ in 0..<5 where field == nil {
                        try await Task.sleep(for: .milliseconds(200))
                        field = await textField(app)
                    }
                    if let rules, let why = rules.typingRefusal(app: app, field: await driver.focused(app), root: window.root) { return await finish(.failed, why) }
                    let had = Self.times(text, in: field?.value)
                    await touch(field?.frame)
                    try await driver.type(text)
                    var landed = false
                    for _ in 0..<5 where field != nil && !landed {
                        landed = Self.times(text, in: await textField(app)?.value) > had
                        if !landed { try await Task.sleep(for: .milliseconds(200)) }
                    }
                    if landed {
                        done.append("typed \(text.count) characters, and they are in the field")
                    } else {
                        unverified = true
                        done.append("sent \(text.count) typed characters but couldn't see them arrive"
                            + (field == nil ? " (no text field has the cursor in \"\(window.root.title ?? app)\"; for a new document press cmd+n first, or click into the text)" : ""))
                    }
                case .clickAt:
                    guard let x = step.x, let y = step.y else { return await finish(.failed, "click_at needs x and y.") }
                    if let why = await needFront() { return await finish(.failed, why) }
                    await touch(CGPoint(x: x, y: y))
                    try await driver.click(at: CGPoint(x: x, y: y))
                    done.append("clicked at \(Int(x)), \(Int(y))")
                case .wait:
                    try await Task.sleep(for: .seconds(min(max(step.seconds ?? 1, 0), 5)))
                    done.append("waited")
                }
            } catch {
                return await finish(.failed, error.localizedDescription)
            }
            // A click or key can bring another app forward: a helper stops there.
            if let rules, step.kind != .wait {
                let front = await driver.frontApp()
                if !rules.allows(front) { return await finish(.failed, "\(front ?? "Another app") came to the front, which the owner didn't name, so I stopped there.") }
            }
        }
        return await finish(unverified ? .unverified : .ok, nil)
    }
}
