import CoreGraphics
import Foundation

/// Turns a window's Accessibility tree into a short numbered list of controls plus the text on screen.
public enum UITree {
    static let interactive: Set<String> = [
        "AXButton", "AXLink", "AXTextField", "AXTextArea", "AXSearchField", "AXCheckBox", "AXRadioButton",
        "AXPopUpButton", "AXComboBox", "AXMenuButton", "AXMenuItem", "AXTab", "AXSlider", "AXDisclosureTriangle", "AXCell",
    ]

    static func words(_ n: UINode) -> String {
        for s in [n.title, n.label, n.placeholder, n.value] {
            if let s, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        return ""
    }

    public static func controls(from root: UINode, maxControls: Int = 400, maxDepth: Int = 30, maxNodes: Int = 3000) -> (controls: [UIControl], text: [String], truncated: Bool) {
        let r = collect(from: root, maxControls: maxControls, maxDepth: maxDepth, maxNodes: maxNodes)
        return (r.controls.map(\.0), r.text, r.truncated)
    }

    /// The controls with the nodes they came from (for acting on them).
    /// Stops after `maxNodes` elements or `maxSeconds`, whichever comes first (huge web pages, hung apps).
    /// With `inView`, only controls whose middle lies inside the window and every scroll area around them are kept.
    static func collect(from root: UINode, maxControls: Int = 400, maxDepth: Int = 30, maxNodes: Int = 3000, maxSeconds: Double = 3, inView: Bool = false) -> (controls: [(UIControl, UINode)], text: [String], truncated: Bool) {
        var controls: [(UIControl, UINode)] = [], text: [String] = [], truncated = false
        var visited = 0
        let deadline = Date().addingTimeInterval(maxSeconds)
        func visit(_ n: UINode, _ depth: Int, _ clip: CGRect?) {
            guard depth <= maxDepth, !truncated else { return }
            visited += 1
            if visited > maxNodes || Task.isCancelled || (visited % 100 == 0 && Date() > deadline) { truncated = true; return }
            if let f = n.frame, f.width <= 0 || f.height <= 0 { return }
            var clip = clip
            if inView, n.role == "AXWindow" || n.role == "AXScrollArea", let f = n.frame { clip = clip.map { $0.intersection(f) } ?? f }
            let seen = !inView || n.frame.map { f in clip?.contains(CGPoint(x: f.midX, y: f.midY)) ?? true } == true
            if n.role == "AXStaticText" {
                let w = words(n)
                if !w.isEmpty { text.append(w) }
            } else if interactive.contains(n.role), seen {
                if controls.count >= maxControls { truncated = true; return }
                let secure = n.subrole == "AXSecureTextField"
                controls.append((UIControl(id: controls.count + 1, role: n.role, text: words(n),
                                           value: secure ? nil : n.value.map { String($0.prefix(300)) }, enabled: n.enabled, frame: n.frame, secure: secure), n))
            }
            for c in n.children { visit(c, depth + 1, clip) }
        }
        visit(root, 0, nil)
        return (controls, text, truncated)
    }

    public static func describe(_ controls: [UIControl], text: [String], truncated: Bool, maxTextChars: Int = 6000) -> String {
        var lines = controls.map { c -> String in
            var line = "\(c.id). \(c.role.hasPrefix("AX") ? String(c.role.dropFirst(2)) : c.role) \"\(c.text)\""
            if c.secure { line += " (password field)" }
            if let v = c.value, !v.isEmpty, v != c.text { line += " = \"\(v.prefix(200))\"" }
            if !c.enabled { line += " (disabled)" }
            return line
        }
        if truncated { lines.append("…more controls not shown") }
        if !text.isEmpty {
            var joined = text.joined(separator: "\n")
            if joined.count > maxTextChars { joined = String(joined.prefix(maxTextChars)) + "…[more not shown]" }
            lines += ["Text on screen:", joined]
        }
        return lines.joined(separator: "\n")
    }
}
