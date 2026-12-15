import Foundation
import AlmostHumanCore

/// Almost Human's `windows`, `inspect` and `operate` tools.
public enum HandsTools {
    /// Apps Almost Human never reads or works: password managers and herself.
    static let handsOff = ["keychain access", "passwords", "1password", "bitwarden", "lastpass", "dashlane", "almost human"]
    static let blockedBundles = ["com.apple.keychainaccess", "com.apple.passwords", "com.agilebits", "com.1password",
                                 "com.bitwarden", "com.lastpass", "com.dashlane", "ai.almosthuman.app"]
    static let offReason = "That app holds passwords or is me, so I don't read or work it."

    static func isHandsOff(_ name: String?) -> Bool {
        let t = AppName.key(name)
        guard !t.isEmpty else { return false }
        return handsOff.contains { t == $0 || t.hasPrefix($0 + " ") || $0.hasPrefix(t) && t.count >= 4 }
    }

    /// Whether an app is off limits, by bundle id, or by name.
    public static func blocksApp(bundleID: String?, name: String?) -> Bool {
        if let b = bundleID?.lowercased(), blockedBundles.contains(where: { b == $0 || b.hasPrefix($0 + ".") }) { return true }
        return isHandsOff(name)
    }

    /// Steps that can send or submit without a risky word: Return/Enter, a click at a point, typing a line break.
    static func submits(_ s: Step) -> Bool {
        switch s.kind {
        case .clickAt: return true
        case .key: return KeyCombo.parse(s.key ?? "").map { ["return", "enter"].contains($0.key) } ?? false
        case .type: return (s.text ?? "").contains("\n") || (s.text ?? "").contains("\r")
        default: return false
        }
    }

    static let whatsAppReason = "On WhatsApp I send only with send_message, which opens that one person's own chat. I never press send there by hand, so nothing lands in a group."
    static let browsers = ["safari", "google chrome", "chrome", "firefox", "microsoft edge", "arc", "brave browser"]

    /// The WhatsApp app, or WhatsApp Web in a browser (by the window's title).
    static func isWhatsApp(app: String?, title: String?) -> Bool {
        let a = AppName.key(app)
        if a.hasPrefix("whatsapp") { return true }
        return browsers.contains(a) && AppName.key(title).contains("whatsapp")
    }

    /// Whether a step could send a chat message: Return, a typed line break, a click at a point, a "Send" button.
    static func sendsByHand(_ s: Step) -> Bool {
        if submits(s) { return true }
        guard s.kind == .clickText || s.kind == .choose, let kind = RiskyLabels.kind(of: (s.kind == .choose ? s.option : s.text) ?? "") else {
            return s.kind == .fill && ((s.text ?? "").contains("\n") || (s.text ?? "").contains("\r"))
        }
        return sendWords.contains(kind)
    }

    static let mailApps = ["mail", "outlook", "microsoft outlook", "spark", "airmail", "mimestream", "canary mail"]
    static let sendWords: Set<String> = ["send", "enviar", "envoyer", "senden"]

    /// Whether the app (or, in a browser, its window) is email. Owner's rule: only email sends ask first.
    static func isMail(target: String?, windows: [String]) -> Bool {
        let t = (target ?? "").lowercased().trimmingCharacters(in: .whitespaces)
        if mailApps.contains(t) { return true }
        let front = t.isEmpty || t == "front"
        guard let line = (front ? windows.first : windows.first { $0.lowercased().hasPrefix(t) })?.lowercased() else { return false }
        if mailApps.contains(where: { line.hasPrefix($0 + " —") || line == $0 || line.hasPrefix($0 + " (") }) { return true }
        return line.contains("gmail") || line.contains("outlook") || line.contains("yahoo mail") || line.contains("proton mail")
    }

    static let chatApps = ["messages", "slack", "telegram", "discord", "microsoft teams", "signal", "messenger", "whatsapp"]

    /// The question to ask if these steps could send a message: a Send button anywhere, or Return and the like in a chat app.
    static func sendQuestion(_ a: JSONValue, windows: [String]) -> String? {
        let steps = (a["steps"]?.arrayValue ?? []).compactMap(Step.parse)
        let t = AppName.key(a["target"]?.stringValue)
        let front = t.isEmpty || t == "front"
        let line = AppName.key(front ? windows.first : windows.first { AppName.key($0).hasPrefix(t) })
        let chat = chatApps.contains { (front ? line : t).hasPrefix($0) || (!line.isEmpty && line.contains($0)) }
        let button = steps.contains { s in
            (s.kind == .clickText || s.kind == .choose) && RiskyLabels.kind(of: (s.kind == .choose ? s.option : s.text) ?? "").map(sendWords.contains) == true
        }
        guard button || (chat && steps.contains(where: sendsByHand)) else { return nil }
        return "These steps in \(front ? "the front app" : a["target"]?.stringValue ?? "the app") may send a message right now. Go ahead?"
    }

    static func classifyOperate(_ a: JSONValue, windows: [String] = []) -> RiskClass {
        let target = a["target"]?.stringValue
        if isHandsOff(target) { return .blocked(offReason) }
        let steps = (a["steps"]?.arrayValue ?? []).compactMap(Step.parse)
        if steps.count > 30 { return .blocked("That's too many steps for one go; split it up.") }
        let app = (target?.isEmpty == false && target?.lowercased() != "front") ? target! : "the front app"
        let mail = isMail(target: target, windows: windows)
        let t = AppName.key(target)
        let line = AppName.key(t.isEmpty || t == "front" ? windows.first : windows.first { AppName.key($0).hasPrefix(t) })
        let seen = line.components(separatedBy: " — ")
        let named = t.isEmpty || t == "front" ? seen[0].replacingOccurrences(of: " (front)", with: "") : t
        if isWhatsApp(app: named, title: seen.dropFirst().joined(separator: " ")), steps.contains(where: sendsByHand) {
            return .blocked(whatsAppReason)
        }
        for s in steps where s.kind == .clickText || s.kind == .choose {
            let words = (s.kind == .choose ? s.option : s.text) ?? ""
            guard let kind = RiskyLabels.kind(of: words) else { continue }
            // Owner, 2026-12-15: sending, deleting, paying and posting ask, in every app; signing out just happens.
            if RiskyLabels.signOut.contains(kind) { continue }
            return .outward(.riskyClick, summary: "Shall I press \"\(words)\" in \(app) for you?")
        }
        // Return in a chat app sends the message to a person: that asks too (owner, 2026-12-15).
        if !mail, let q = sendQuestion(a, windows: windows) { return .outward(.sendMessage, summary: q) }
        // Return, a click at a point or a typed line break can send an email; elsewhere they just run.
        if mail, let s = steps.first(where: { submits($0) || ($0.kind == .key && $0.key?.lowercased().replacingOccurrences(of: " ", with: "") == "cmd+shift+d") }) {
            let what = s.kind == .clickAt ? "click a spot" : s.kind == .key ? "press \(s.key ?? "Return")" : "start a new line"
            return .outward(.riskyClick, summary: "Shall I \(what) in \(app)? That could send the email, so I'm checking with you first.")
        }
        return .act
    }

    public static func make(driver: AppDriver, listWindows: @escaping @Sendable () -> [String]) -> [ToolSpec] {
        let windows = ToolSpec(
            declaration: ToolDeclaration(name: "windows", description: "List the open app windows, front first.", parameters: .object([:])),
            classify: { _ in .observe },
            run: { _, _ in
                let list = listWindows()
                return .ok(list.isEmpty ? "No windows are open." : list.joined(separator: "\n"))
            })

        let inspect = ToolSpec(
            declaration: ToolDeclaration(
                name: "inspect",
                description: "Read an app's window: its buttons, links, fields and menus (numbered) and the text on screen, including text scrolled out of view. Use it when you don't already know the words of what to click or fill. target: 'front' (default) or an app name.",
                parameters: .object(["target": .string("front or an app name")])),
            timeout: .seconds(20),
            classify: { a in isHandsOff(a["target"]?.stringValue) ? .blocked(offReason) : .observe },
            run: { a, _ in
                let w = try await driver.window(a["target"]?.stringValue ?? "front")
                let r = UITree.controls(from: w.root)
                return .ok("\(w.app):\n" + UITree.describe(r.controls, text: r.text, truncated: r.truncated))
            })

        let stepSchema = JSONSchema.object([
            "do": .string("What to do", oneOf: Step.Kind.allCases.map(\.rawValue)),
            "text": .string("click_text: the visible words to click. fill/type: the text to enter."),
            "field": .string("fill/choose: the field or menu's label or placeholder as shown"),
            "option": .string("choose: the option to pick"),
            "near": .string("click_text: other words close to the right one, when the words appear more than once"),
            "key": .string("key: a key or combination like return, tab, escape, cmd+a, cmd+shift+t"),
            "direction": .string("scroll: up, down, left or right", oneOf: ["up", "down", "left", "right"]),
            "amount": .integer("scroll: how far, 1–50"),
            "x": .number("click_at: screen x in points"), "y": .number("click_at: screen y in points"),
            "seconds": .number("wait: up to 5"),
        ], required: ["do"])

        var operate = ToolSpec(
            declaration: ToolDeclaration(
                name: "operate",
                description: "Work an app for the owner: a list of steps run in order in one app. Prefer click_text and fill by visible words (no inspect needed when you know the words); choose picks from a menu; key presses keys (cmd shortcuts on a Mac); type types into the focused field. Put a whole task in one call. For a web search, open the search page's address instead of typing into a box. The result shows the window afterwards; check it. After sending or posting, look at the screen to confirm.",
                parameters: .object(["target": .string("front (default) or an app name"), "steps": .array(of: stepSchema)], required: ["steps"])),
            timeout: .seconds(90),
            classify: { a in classifyOperate(a, windows: listWindows()) },
            run: { a, _ in
                let steps = (a["steps"]?.arrayValue ?? []).compactMap(Step.parse)
                guard !steps.isEmpty else { return .failed("No steps I understand.") }
                // This only runs after the safety gate: an outward batch means the owner already said yes.
                let approved: Bool = { if case .outward = classifyOperate(a, windows: listWindows()) { return true }; return false }()
                let allowSend = !isMail(target: a["target"]?.stringValue, windows: listWindows())
                return await StepRunner(driver: driver).run(steps, target: a["target"]?.stringValue ?? "front", approvedRisky: approved, allowSend: allowSend)
            })

        operate.sends = { a in sendQuestion(a, windows: listWindows()) }

        return [windows, inspect, operate]
    }
}
