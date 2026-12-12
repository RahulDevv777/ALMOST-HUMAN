import CoreGraphics
import Foundation
import AlmostHumanCore

/// What the owner's "take over …" asks for. Made by code from their own words only: no model decides to start.
public struct HelperPlan: Sendable, Equatable {
    public let task: String
    public let apps: [String]
    /// Everything the owner said, for "was this address named".
    public let words: String

    public init(task: String, apps: [String], words: String) { self.task = task; self.apps = apps; self.words = words }
}

public enum HelperStart: Sendable, Equatable {
    case start(HelperPlan)
    /// Something to say instead of starting.
    case say(String)
}

extension HelperPlan {
    /// "take over" at the start of the words or of any sentence in them, after at most some small talk.
    static var opening: String { #"(?:^|[.!?])\W*(?:(?:hey|hi|ok|okay|so|now|right|alright|all\W+right|sure|yes|yeah|well|um|uh|great|good|thanks|thank\W+you|\#(Called.regex)|please|go\W+ahead(?:\W+and)?|(?:can|could|will|would)\W+you|i\W+(?:want|need)\W+you\W+to)\W+)*take[\s-]?over(?:\W+(?:my|the)\W+(?:mouse|screen|mac|computer|keyboard)(?:\W+and\W+(?:keyboard|mouse))?)?\W+(?:and\W+|to\W+)?"# }

    /// The words speak of taking over, whether or not they ask for it.
    public static func mentions(_ words: String) -> Bool { words.range(of: #"\btake[\s-]?over\b"#, options: [.regularExpression, .caseInsensitive]) != nil }
    static let aliases = ["chrome": "Google Chrome", "vscode": "Visual Studio Code", "edge": "Microsoft Edge"]

    /// nil: not a "take over" request at all.
    public static func parse(_ words: String, installed: [String]) -> HelperStart? {
        guard let m = words.range(of: opening, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let task = String(words[m.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        // "take over Safari …" starts with the app; "take over and find …" starts with something to do.
        let verbFirst = words[m].range(of: #"\W(?:and|to)\W+$"#, options: [.regularExpression, .caseInsensitive]) != nil
        let apps = named(in: task, installed: installed, atStart: !verbFirst)
        if let never = apps.first(where: HandRules.isNever) { return .say("I won't take over \(never). Do that part yourself.") }
        guard !task.isEmpty, !apps.isEmpty else { return .say("Which app should I work in? Say take over again and name it.") }
        return .start(HelperPlan(task: task, apps: apps, words: words))
    }

    /// Apps the words say to work in, also when heard in pieces ("text edit"). A name that is just an ordinary word
    /// ("find my notes", "the home page") doesn't count: it must start the task, follow "in", "open" and the like,
    /// or be joined to an app that does.
    static func named(in text: String, installed: [String], atStart: Bool = true) -> [String] {
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        func squash(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        var names = Dictionary(installed.map { (squash($0), $0) }, uniquingKeysWith: { a, _ in a })
        for (said, app) in aliases where installed.contains(app) { names[said] = app }
        var out: [String] = [], i = 0, lastEnd: Int?
        while i < words.count {
            // The longest name starting here.
            guard let j = (i..<min(i + 4, words.count)).reversed().first(where: { names[words[i...$0].joined()] != nil }),
                  let app = names[words[i...j].joined()] else { i += 1; continue }
            var k = i - 1
            while k >= 0, ["the", "a", "an", "my", "new", "our"].contains(words[k]) { k -= 1 }
            let after = k >= 0 && ["in", "into", "on", "open", "using", "use", "inside"].contains(words[k])
            let direct = i > 0 && ["to", "with"].contains(words[i - 1])
            let joined = lastEnd.map { end in words[(end + 1)..<i].allSatisfy { ["and", "then", "or", "also", "the"].contains($0) } } ?? false
            let thing = j + 1 < words.count && ["page", "button", "tab", "screen", "menu", "link", "section", "folder"].contains(words[j + 1])
            if ((i == 0 && atStart) || after || direct || joined), !thing {
                if !out.contains(app) { out.append(app) }
                lastEnd = j
            }
            i = j + 1
        }
        return out
    }

    /// Apps on this Mac, by the names shown for them.
    public static func installedApps() -> [String] {
        let home = NSHomeDirectory()
        let folders = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities", home + "/Applications"]
        let found = folders.flatMap { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }
            .filter { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) }
        return Array(Set(found + ["Safari", "Finder"])).sorted()
    }
}

/// What a helper may do, held in code. Checked on the call and again on the app really found.
public struct HandRules: Sendable {
    let apps: Set<String>
    public init(apps: [String]) { self.apps = Set(apps.map { AppName.key($0) }) }

    static let never = ["terminal", "iterm", "iterm2", "warp", "ghostty", "kitty", "alacritty", "script editor", "automator", "shortcuts", "system settings", "claude"]
    static let editors = ["xcode", "visual studio code", "code", "cursor", "antigravity", "antigravity ide", "zed", "sublime text", "intellij idea", "pycharm", "webstorm", "android studio"]
    static let plainKeys: Set<String> = ["return", "enter", "tab", "escape", "esc", "space", "up", "down", "left", "right", "pageup", "pagedown", "home", "end"]
    static let commandKeys: Set<String> = ["a", "c", "f", "n", "t", "z"]

    static func isNever(_ app: String) -> Bool { never.contains(AppName.key(app)) || HandsTools.isHandsOff(app) }
    static func isBrowser(_ app: String) -> Bool { HandsTools.browsers.contains(AppName.key(app)) }

    func allows(_ app: String?) -> Bool {
        let a = AppName.key(app)
        return !a.isEmpty && apps.contains(a) && !Self.isNever(a)
    }

    private func outside(_ app: String?) -> String { "\(app?.isEmpty == false ? app! : "That app") isn't one the owner named. Name an allowed app as the target." }

    /// Keys that press whatever has the focus.
    static func presses(_ combo: String) -> Bool { KeyCombo.parse(combo).map { !$0.cmd && ["return", "enter", "space"].contains($0.key) } ?? false }

    /// One step in the app it would really act on.
    public func refusal(_ s: Step, app: String) -> String? {
        guard allows(app) else { return outside(app) }
        let a = AppName.key(app)
        if Self.editors.contains(a), s.kind != .scroll, s.kind != .wait { return "In \(app) I only read and scroll." }
        if s.kind == .clickAt { return "I don't click bare screen points on my own." }
        let browser = Self.isBrowser(a)
        let submits = browser || HandsTools.chatApps.contains(a) || HandsTools.mailApps.contains(a)
        if submits, [s.text, s.option].contains(where: { $0?.contains(where: \.isNewline) == true }), s.kind == .type || s.kind == .fill {
            return "I don't type line breaks in \(app): they can send."
        }
        guard s.kind == .key else { return nil }
        guard let k = KeyCombo.parse(s.key ?? ""), !k.ctrl, !k.option, !k.shift,
              k.cmd ? Self.commandKeys.contains(k.key) : Self.plainKeys.contains(k.key) else { return "I don't press \(s.key ?? "that key") on my own." }
        if submits, !k.cmd, ["return", "enter"].contains(k.key) { return "I don't press Return in \(app): it can send." }
        if browser, k.cmd, ["t", "n"].contains(k.key) { return "I don't open new tabs or windows in \(app): the cursor lands in the address bar." }
        return nil
    }

    /// In a browser, text goes only into a field inside the web page: never the address bar, and never blind.
    func typingRefusal(app: String, field: UINode?, root: UINode) -> String? {
        if field?.subrole == "AXSecureTextField" { return "That's a password field; the owner types it." }
        guard Self.isBrowser(app) else { return nil }
        guard let f = field?.frame, Self.webAreas(root).contains(where: { $0.contains(CGPoint(x: f.midX, y: f.midY)) }) else {
            return "In \(app) I only type into a box inside the page, never the address bar. Click the box first."
        }
        return nil
    }

    private static func webAreas(_ n: UINode, depth: Int = 0) -> [CGRect] {
        if n.role == "AXWebArea" { return n.frame.map { [$0] } ?? [] }
        return depth < 20 ? n.children.flatMap { webAreas($0, depth: depth + 1) } : []
    }

    /// A whole call, before it runs.
    public func refusal(tool: String, args a: JSONValue) -> String? {
        let target = a["target"]?.stringValue ?? ""
        guard allows(target) else { return outside(target) }
        guard tool == "operate" else { return nil }
        return (a["steps"]?.arrayValue ?? []).compactMap(Step.parse).lazy.compactMap { refusal($0, app: target) }.first
    }
}
