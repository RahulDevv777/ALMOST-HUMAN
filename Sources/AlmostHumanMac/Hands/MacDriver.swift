import AppKit
import Carbon
import ApplicationServices
import ScreenCaptureKit
import Vision

/// Works real apps: Accessibility to read and press, CGEvents for keys, typing, scrolling and clicks,
/// and Vision to find words Accessibility can't see.
public struct MacDriver: AppDriver {
    public init() {}

    private func app(_ target: String) async throws -> NSRunningApplication {
        guard AXIsProcessTrusted() else {
            throw HandsError("Accessibility permission is off for Almost Human. Turn it on in System Settings, Privacy & Security, Accessibility.")
        }
        let t = AppName.key(target)
        let me = ProcessInfo.processInfo.processIdentifier
        let found: NSRunningApplication? = await MainActor.run {
            if t.isEmpty || t == "front" { return NSWorkspace.shared.frontmostApplication }
            let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            return apps.first { AppName.key($0.localizedName) == t } ?? apps.first { AppName.key($0.localizedName).hasPrefix(t) }
        }
        guard let found, found.processIdentifier != me else { throw HandsError("\(target) isn't open. Open it first.") }
        // Checked on the app actually found (also when the target was "front"), every step.
        if HandsTools.blocksApp(bundleID: found.bundleIdentifier, name: found.localizedName) { throw HandsError(HandsTools.offReason) }
        return found
    }

    public func window(_ target: String) async throws -> (app: String, root: UINode) {
        let a = try await app(target)
        let el = AXUIElementCreateApplication(a.processIdentifier)
        AXUIElementSetMessagingTimeout(el, 0.5)
        var w: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXFocusedWindowAttribute as CFString, &w) != .success || w == nil {
            var list: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXWindowsAttribute as CFString, &list) == .success, let first = (list as? [AXUIElement])?.first {
                w = first
            }
        }
        guard let w else { throw NoWindowError(app: a.localizedName ?? target) }
        return (a.localizedName ?? target, AXNode(w as! AXUIElement))
    }

    public func frontApp() async -> String? {
        await MainActor.run { NSWorkspace.shared.frontmostApplication?.localizedName }
    }

    public func bringToFront(_ name: String) async -> Bool {
        guard let a = try? await app(name) else { return false }
        await MainActor.run { _ = a.activate() }
        for _ in 0..<20 {
            let front = await MainActor.run { NSWorkspace.shared.frontmostApplication?.processIdentifier }
            if front == a.processIdentifier { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    public func focused(_ target: String) async -> UINode? {
        guard let a = try? await app(target) else { return nil }
        let el = AXUIElementCreateApplication(a.processIdentifier)
        AXUIElementSetMessagingTimeout(el, 0.5)
        var f: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXFocusedUIElementAttribute as CFString, &f) == .success, let f else { return nil }
        return AXNode(f as! AXUIElement)
    }

    static let keyCodes: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14,
        "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29,
        "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
        "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51, "escape": 53, "esc": 53,
        "left": 123, "right": 124, "down": 125, "up": 126, "pageup": 116, "pagedown": 121, "home": 115, "end": 119,
        "[": 33, "]": 30, ",": 43, ".": 47, "-": 27, "=": 24, "/": 44, ";": 41, "'": 39, "\\": 42, "`": 50,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111,
    ]

    public func key(_ combo: String) async throws {
        guard let k = KeyCombo.parse(combo), let code = Self.keyCodes[k.key] else { throw HandsError("I don't know the key \(combo).") }
        // Key codes follow key positions on a US keyboard; on other layouts a letter shortcut could be another key
        // (cmd+a becomes cmd+q on AZERTY), so those are refused.
        let needsUS = k.key.count == 1 && (k.cmd || k.ctrl || k.option)
        if needsUS, !(await Self.usLayout()) {
            throw HandsError("Your keyboard layout isn't US, so I won't press letter shortcuts like \(combo). Use the menus instead.")
        }
        var flags = CGEventFlags()
        if k.cmd { flags.insert(.maskCommand) }
        if k.shift { flags.insert(.maskShift) }
        if k.option { flags.insert(.maskAlternate) }
        if k.ctrl { flags.insert(.maskControl) }
        try Task.checkCancellation()
        for e in Self.keyEvents(code, flags) { e.post(tap: .cghidEventTap) }
        try await Task.sleep(for: .milliseconds(60))
    }

    /// Down with the modifiers, up without: a release that still carries them leaves the Mac believing they're held,
    /// and every later word becomes a shortcut (BUG-37).
    static func keyEvents(_ code: CGKeyCode, _ flags: CGEventFlags) -> [CGEvent] {
        [true, false].compactMap { down in
            let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
            e?.flags = down ? flags : []
            return e
        }
    }

    /// Text never carries modifiers, whatever the Mac thinks is held.
    static func textEvents(_ utf16: [UInt16]) -> [CGEvent] {
        [true, false].compactMap { down in
            let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
            e?.flags = []
            e?.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: utf16)
            return e
        }
    }

    /// Main thread only: macOS stops the app if the layout is read anywhere else (BUG-16).
    @MainActor static func usLayout() -> Bool {
        guard let src = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) else { return false }
        let id = Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
        return ["com.apple.keylayout.US", "com.apple.keylayout.ABC", "com.apple.keylayout.USExtended", "com.apple.keylayout.British", "com.apple.keylayout.Australian", "com.apple.keylayout.Canadian"].contains(id)
    }

    public func type(_ text: String) async throws {
        var rest = Substring(text)
        while !rest.isEmpty {
            try Task.checkCancellation()
            let piece = Array(rest.prefix(20).utf16)
            rest = rest.dropFirst(20)
            for e in Self.textEvents(piece) { e.post(tap: .cghidEventTap) }
            try await Task.sleep(for: .milliseconds(15))
        }
    }

    public func scroll(_ direction: String, amount: Int, in frame: CGRect?) async throws {
        let n = Int32(amount)
        let (dy, dx): (Int32, Int32) = switch direction.lowercased() {
        case "up": (n, 0)
        case "left": (0, n)
        case "right": (0, -n)
        default: (-n, 0)
        }
        // Posted at the window's centre without moving the owner's pointer.
        if let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0) {
            if let f = frame { e.location = CGPoint(x: f.midX, y: f.midY) }
            e.flags = []
            e.post(tap: .cghidEventTap)
        }
        try await Task.sleep(for: .milliseconds(150))
    }

    public func click(at point: CGPoint) async throws {
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
            e?.flags = []
            e?.post(tap: .cghidEventTap)
        }
        try await Task.sleep(for: .milliseconds(100))
    }

    public func findTextOnScreen(_ words: String, app name: String) async throws -> (point: CGPoint, text: String)? {
        let a = try await app(name)
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let windows = content.windows.filter { $0.owningApplication?.processID == a.processIdentifier && $0.windowLayer == 0 }
        guard let window = windows.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else { return nil }
        let config = SCStreamConfiguration()
        config.width = Int(window.frame.width * 2); config.height = Int(window.frame.height * 2)
        let image = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: config)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        try VNImageRequestHandler(cgImage: image).perform([request])
        let want = TextMatch.normal(words)
        let hits = (request.results ?? []).compactMap { obs -> (CGRect, String)? in
            guard let s = obs.topCandidates(1).first?.string, TextMatch.normal(s).contains(want) else { return nil }
            return (obs.boundingBox, s)
        }
        // An exact match beats words that merely contain the request ("end" must not pick "Send").
        guard let (box, text) = hits.first(where: { TextMatch.normal($0.1) == want }) ?? hits.first else { return nil }
        let f = window.frame
        return (CGPoint(x: f.minX + box.midX * f.width, y: f.minY + (1 - box.midY) * f.height), text)
    }

    /// Open windows, front first, as "App — Title".
    public static func listWindows() -> [String] {
        let me = ProcessInfo.processInfo.processIdentifier
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var out: [String] = []
        for w in info {
            guard (w[kCGWindowLayer as String] as? Int) == 0, (w[kCGWindowOwnerPID as String] as? Int32) != me,
                  let app = w[kCGWindowOwnerName as String] as? String else { continue }
            let title = (w[kCGWindowName as String] as? String) ?? ""
            let line = AppName.clean(title.isEmpty ? app : "\(app) — \(title)")
            if !out.contains(line) { out.append(line) }
        }
        if let first = out.first { out[0] = first + " (front)" }
        return out
    }
}
