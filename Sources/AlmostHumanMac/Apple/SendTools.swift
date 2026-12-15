import Foundation
import AlmostHumanCore

/// `send_message`: the one way Almost Human sends a message or an email. Owner's rule (2026-12-02): email asks
/// first with the exact recipient, subject and text; iMessage and SMS just send.
public enum SendTools {
    static let messagesSend = """
    on run argv
        set theHandle to item 1 of argv
        set msg to item 2 of argv
        set kind to item 3 of argv
        tell application "Messages"
            if kind is "SMS" then
                set svc to 1st account whose service type = SMS
            else
                set svc to 1st account whose service type = iMessage
            end if
            send msg to participant theHandle of svc
        end tell
        return "sent"
    end run
    """

    /// argv: to, subject, body.
    static let mailSend = """
    on run argv
        tell application "Mail"
            set m to make new outgoing message with properties {subject:(item 2 of argv), content:(item 3 of argv), visible:false}
            tell m to make new to recipient at end of to recipients with properties {address:(item 1 of argv)}
            send m
        end tell
        return "sent"
    end run
    """

    enum Channel: String {
        case imessage, sms, mail, whatsapp, slack
        var spoken: String {
            switch self {
            case .imessage: "iMessage"
            case .sms: "text message"
            case .mail: "email"
            case .whatsapp: "WhatsApp"
            case .slack: "Slack"
            }
        }
    }

    static let callingCodes = ["IN": "91", "US": "1", "CA": "1", "GB": "44", "AE": "971", "AU": "61", "SG": "65", "DE": "49",
                               "FR": "33", "SA": "966", "QA": "974", "MY": "60", "NZ": "64", "IE": "353", "ZA": "27", "NG": "234", "PK": "92"]

    /// National number lengths, to tell "already has the country code" from a local number.
    static let nationalLengths: [String: Set<Int>] = ["IN": [10], "US": [10], "CA": [10], "GB": [10], "AE": [9], "AU": [9], "SG": [8],
        "DE": [10, 11], "FR": [9], "SA": [9], "QA": [8], "MY": [9, 10], "NZ": [8, 9, 10], "IE": [9], "ZA": [9], "NG": [10], "PK": [10]]

    /// A phone number in full international form, or nil when the country can't be known (review I5):
    /// then nothing is sent and the owner is asked for the full number. Short codes stay as they are.
    static func e164(_ number: String, region: String) -> String? {
        var raw = number.trimmingCharacters(in: .whitespaces)
        if raw.hasPrefix("+") {
            raw = raw.replacingOccurrences(of: "(0)", with: "")
            return "+" + raw.filter(\.isNumber)
        }
        var digits = raw.filter(\.isNumber)
        if digits.count < 7 { return digits }
        if digits.hasPrefix("00") { return "+" + digits.dropFirst(2) }
        let r = region.uppercased()
        guard let code = callingCodes[r], let lengths = nationalLengths[r] else { return nil }
        if digits.hasPrefix("0") { digits.removeFirst(); return "+" + code + digits }   // trunk 0: a local number
        if digits.hasPrefix(code), lengths.contains(digits.count - code.count), !lengths.contains(digits.count) { return "+" + digits }
        return "+" + code + digits
    }

    /// The channel asked for. An address with no channel, or any spelling of email, is mail (the kind that
    /// asks first); an unknown channel is nil and sends nothing.
    static func channel(_ a: JSONValue) -> Channel? {
        let raw = (a["channel"]?.stringValue ?? "").lowercased().trimmingCharacters(in: .whitespaces)
        if ["mail", "email", "e-mail", "gmail"].contains(raw) { return .mail }
        if raw.isEmpty { return a["to"]?.stringValue?.contains("@") == true ? .mail : .imessage }
        if ["imessage", "message", "messages", "text"].contains(raw) { return .imessage }
        if raw == "sms" { return .sms }
        if raw == "whatsapp" || raw == "whats app" { return .whatsapp }
        if raw == "slack" { return .slack }
        return a["to"]?.stringValue?.contains("@") == true ? .mail : nil
    }

    /// One line, quotes and line breaks made visible, so the approval can't be dressed up.
    static func shown(_ s: String) -> String {
        s.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ⏎ ").replacingOccurrences(of: "\"", with: "”")
    }

    public static func make(contacts: ContactBook, run: @escaping Script.Runner = Script.live, driver: AppDriver = MacDriver(),
                            openURL: @escaping NotesMail.Opener = NotesMail.openInBrowser,
                            region: String = Locale.current.region?.identifier ?? "", settle: Duration = .milliseconds(1500)) -> [ToolSpec] {
        var send = ToolSpec(
            declaration: ToolDeclaration(
                name: "send_message",
                description: "Send a message for the owner (they are asked first, with who and what). channel: imessage (default) or sms through Messages; whatsapp (to one person: a name from Contacts or a phone number; it opens only that person's own chat, never a group — if it can't, tell the owner and don't try WhatsApp by hand); slack (to a person's or channel's name, through the Slack app); mail through Apple Mail (with subject; shown to the owner to approve first). to: a name from Contacts, a phone number (local numbers are fine) or an email address. Always use this for messages instead of clicking through the apps. A message to go at a later time is scheduled_message, not this.",
                parameters: .object([
                    "to": .string("Name, phone number or email address"), "text": .string("The exact message"),
                    "channel": .string("imessage, sms, whatsapp, slack or mail", oneOf: ["imessage", "sms", "whatsapp", "slack", "mail"]), "subject": .string("mail: the subject"),
                ], required: ["to", "text"])),
            timeout: .seconds(60),
            classify: { a in
                guard let channel = channel(a) else { return .act }  // sends nothing; run says why
                // A message to a person asks first, with who and what (owner, 2026-12-15).
                if channel != .mail {
                    let to = shown(a["to"]?.stringValue ?? "?"), text = shown(a["text"]?.stringValue ?? "")
                    return .outward(.sendMessage, summary: "Shall I send this to \(to) on \(channel.spoken): \"\(text)\"?")
                }
                // An email is approved with its exact address, so a name is looked up first (and sends nothing).
                guard a["to"]?.stringValue?.contains("@") == true else { return .act }
                let subject = a["subject"]?.stringValue ?? ""
                return .outward(.sendMail, summary: "Here's the email for \(shown(a["to"]?.stringValue ?? "?"))" + (subject.isEmpty ? "" : ", subject \"\(shown(subject))\"")
                                 + ":\n\"\(shown(a["text"]?.stringValue ?? ""))\"\nShall I send it?")
            },
            run: { a, _ in
                guard let channel = channel(a) else {
                    return .failed("Nothing sent: I can send by imessage, sms, whatsapp, slack or mail. For other apps, use operate.")
                }
                let to = a["to"]?.stringValue?.trimmingCharacters(in: .whitespaces) ?? ""
                let text = a["text"]?.stringValue ?? ""
                guard !to.isEmpty, !text.isEmpty else { return .failed("I need who to send it to and what to say.") }
                if channel == .mail, !to.contains("@") {
                    let hint: String
                    if case .success(let r) = await recipient(to, channel: .mail, contacts: contacts) { hint = " \(r.name)'s is \(r.handle)." } else { hint = "" }
                    return .failed("Nothing sent: an email needs the exact address so the owner can approve it.\(hint) Call send_message again with that address.")
                }
                if channel == .slack { return await slack(to: to, text: text, driver: driver, openURL: openURL, settle: settle) }
                let who: (name: String, handle: String)
                switch await recipient(to, channel: channel, contacts: contacts) {
                case .failure(let e): return .failed(e.errorDescription ?? "I couldn't work out who that is.")
                case .success(let r): who = r
                }
                if channel == .mail {
                    _ = try await run(mailSend, [who.handle, a["subject"]?.stringValue ?? "", text])
                    return .ok("Emailed \(who.name) (\(who.handle)).")
                }
                let handle: String
                if who.handle.contains("@") { handle = who.handle }
                else if let full = e164(who.handle, region: region) { handle = full }
                else {
                    return .failed("Nothing sent: I can't tell which country \(who.handle) is in. Tell me the full number with the country code (like +91…).")
                }
                if channel == .whatsapp {
                    return await whatsapp(name: who.name, phone: handle, text: text, driver: driver, openURL: openURL, settle: settle)
                }
                _ = try await run(messagesSend, [handle, text, channel == .sms ? "SMS" : "iMessage"])
                return .ok("Sent to \(who.name) by \(channel == .sms ? "SMS" : "iMessage") (\(handle)).")
            })
        send.sends = { a in
            guard let channel = channel(a) else { return nil }
            return "Send \"\(shown(a["text"]?.stringValue ?? ""))\" to \(shown(a["to"]?.stringValue ?? "?")) by \(channel.rawValue) right now?"
        }
        return [send]
    }

    /// A phone number or address as given, or the one person in Contacts with that name.
    static func recipient(_ to: String, channel: Channel, contacts: ContactBook) async -> Result<(name: String, handle: String), HandsError> {
        if to.contains("@") { return .success((to, to)) }
        let digits = to.filter { $0.isNumber }
        if digits.count >= 6, to.allSatisfy({ $0.isNumber || " +-().".contains($0) }) {
            if channel == .mail { return .failure(HandsError("An email needs an email address, not a phone number.")) }
            return .success((to, to))
        }
        let found: [ContactInfo]
        do { found = try await contacts.find(to) } catch { return .failure(HandsError(error.localizedDescription)) }
        let usable = found.filter { switch channel { case .mail: !$0.emails.isEmpty; case .sms, .whatsapp, .slack: !$0.phones.isEmpty; case .imessage: !$0.phones.isEmpty || !$0.emails.isEmpty } }
        let exact = usable.filter { $0.name.compare(to, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        let pick = exact.count == 1 ? exact : usable
        switch pick.count {
        case 0:
            if !found.isEmpty, channel == .mail { return .failure(HandsError("\(found[0].name) has no email address in Contacts.")) }
            if !found.isEmpty, channel == .sms || channel == .whatsapp { return .failure(HandsError("\(found[0].name) has no phone number in Contacts.")) }
            return .failure(HandsError("Nothing sent: I can't find \(to) in Contacts. Give me their number or address."))
        case 1:
            let c = pick[0]
            let handle = channel == .mail ? c.emails[0] : (c.phones.first ?? c.emails[0])
            return .success((c.name, handle))
        default:
            return .failure(HandsError("Nothing sent: \(pick.prefix(5).map(\.name).joined(separator: " or ")) — which one?"))
        }
    }

    static let boxRoles: Set<String> = ["AXTextArea", "AXTextField", "AXComboBox", "AXSearchField"]

    /// The app's text boxes and their contents, read through Accessibility.
    static func boxes(_ app: String, driver: AppDriver) async -> (title: String, boxes: [(role: String, value: String)])? {
        guard let w = try? await driver.window(app) else { return nil }
        let found = UITree.collect(from: w.root)
        return (w.root.title ?? "", found.controls.map(\.1).filter { boxRoles.contains($0.role) }.map { ($0.role, $0.value ?? "") })
    }

    static func squashed(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// Whether Slack's window title ("design-team (Channel) - Acme - Slack", "Priya Shah (DM) - Acme - Slack")
    /// shows the chat asked for: the same name, or a direct message whose first name matches.
    static func slackChat(_ title: String, is to: String) -> Bool {
        let first = title.components(separatedBy: " - ").first ?? title
        let chat = first.replacingOccurrences(of: #"\s*\([^)]*\)\s*$"#, with: "", options: .regularExpression)
        if squashed(chat) == squashed(to) { return true }
        let dm = first.contains("(DM)") || first.contains("(Direct")
        return dm && chat.split(separator: " ").first.map { squashed(String($0)) == squashed(to) } == true
    }

    /// WhatsApp's own chat link opens that person's chat with the message typed in. Return is pressed only
    /// once the message is seen in the box, and it's "sent" only when the box has emptied (review I4).
    static func whatsapp(name: String, phone: String, text: String, driver: AppDriver, openURL: NotesMail.Opener, settle: Duration) async -> ToolResult {
        var c = URLComponents()
        c.scheme = "whatsapp"; c.host = "send"
        c.queryItems = [.init(name: "phone", value: phone.filter(\.isNumber)), .init(name: "text", value: text)]
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = c.url, await openURL(url) else { return .failed("I couldn't open WhatsApp. Is it installed?") }
        let want = squashed(String(text.prefix(40)))
        var ready = false
        for _ in 0..<20 where !ready {   // up to ~10 s for WhatsApp to open the chat
            try? await Task.sleep(for: settle / 3)
            guard await driver.bringToFront("WhatsApp") else { continue }
            // Both checks at once, not one after the other: each can take seconds in WhatsApp's big window, and one
            // message took 35 s to send (owner's log, 2026-12-15).
            async let inBox = boxes("WhatsApp", driver: driver)
            async let onScreen = try? driver.findTextOnScreen(String(text.prefix(25)), app: "WhatsApp")
            if let b = await inBox, b.boxes.contains(where: { squashed($0.value).contains(want) }) { ready = true }
            if let seen = await onScreen, seen != nil { ready = true }
        }
        guard ready else {
            return .failed("Nothing sent: WhatsApp didn't show the message in \(name)'s chat, so I didn't press send.")
        }
        do { try await driver.key("return") } catch { return .failed("The message is typed in WhatsApp but not sent: I couldn't press Enter (\(error.localizedDescription)).") }
        try? await Task.sleep(for: settle / 2)
        if let b = await boxes("WhatsApp", driver: driver), !b.boxes.isEmpty {
            if b.boxes.contains(where: { squashed($0.value).contains(want) }) {
                return .failed("The message is typed in \(name)'s WhatsApp chat but not sent. Press Enter there to send it.")
            }
            return .ok("Sent to \(name) on WhatsApp (\(phone)).")
        }
        return .unverified("Sent to \(name) on WhatsApp (\(phone)): I pressed Enter but couldn't read the chat to confirm.")
    }

    /// Slack's quick switcher (⌘K) opens the chat; the message is typed only once the open chat is the one
    /// named, and nothing is sent if the name lands anywhere else (review C2).
    static func slack(to: String, text: String, driver: AppDriver, openURL: NotesMail.Opener, settle: Duration) async -> ToolResult {
        guard await driver.bringToFront("Slack") else {
            return .failed("Nothing sent: Slack isn't open. Open Slack and let it finish loading, then ask me again.")
        }
        let name = squashed(to)
        do {
            try await driver.key("escape")
            try await driver.key("cmd+k"); try await Task.sleep(for: settle / 3)
            try await driver.type(to); try await Task.sleep(for: settle / 2)
        } catch { return .failed("Nothing sent: Slack didn't take the keys (\(error.localizedDescription)).") }
        // The name must be in the switcher's search box, never in a message box.
        guard let b = await boxes("Slack", driver: driver) else { return .failed("Nothing sent: I couldn't read Slack's window.") }
        if b.boxes.contains(where: { $0.role == "AXTextArea" && squashed($0.value).contains(name) }) {
            try? await driver.key("escape")
            return .failed("Nothing sent: the name went into a message box instead of Slack's search (Slack may still be loading). Clear that box and ask me again.")
        }
        guard b.boxes.contains(where: { $0.role != "AXTextArea" && squashed($0.value) == name }) else {
            try? await driver.key("escape")
            return .failed("Nothing sent: Slack's search didn't open, so I stopped.")
        }
        do { try await driver.key("return"); try await Task.sleep(for: settle) } catch { return .failed("Nothing sent: \(error.localizedDescription)") }
        // The open chat must be the one asked for.
        guard await driver.bringToFront("Slack"), let opened = await boxes("Slack", driver: driver),
              slackChat(opened.title, is: to) else {
            return .failed("Nothing sent: Slack opened a different chat than \(to), so I stopped.")
        }
        do {
            let lines = text.components(separatedBy: "\n")
            for (i, line) in lines.enumerated() {
                if i > 0 { try await driver.key("shift+return") }
                if !line.isEmpty { try await driver.type(line) }
            }
            try await driver.key("return")
        } catch { return .failed("Slack didn't take the message: \(error.localizedDescription)") }
        return .unverified("Sent to \(to) on Slack (the chat open was \"\(opened.title)\"). Look at the screen to confirm.")
    }
}
