import Foundation

/// The Activity page as a story: one line per thing the owner asked, not one per step, and none of her background
/// bookkeeping (owner, 2026-12-11: "it looks so odd, continuously logging"). Built only from action names and plain
/// notes: the log never keeps what the owner said.
public enum ActivityStory {
    public struct Moment: Sendable, Equatable, Identifiable {
        public let id: Int64
        public let at: Date
        public let title: String
        public let result: HistoryRow.Result
        /// How many actions it took (1 for a notice).
        public let steps: Int
    }

    /// `rows` newest first, as `ActivityLog.history` gives them; moments come back newest first too.
    public static func moments(_ rows: [HistoryRow]) -> [Moment] {
        var out: [Moment] = []
        var turnAt: [Int: Int] = [:]          // turn → index in `out`
        var tools: [Int: [HistoryRow]] = [:]
        for r in rows {
            if let tool = r.tool, r.turn > 0 {
                if turnAt[r.turn] == nil {
                    turnAt[r.turn] = out.count
                    out.append(Moment(id: r.id, at: r.at, title: "", result: .worked, steps: 0))
                }
                tools[r.turn, default: []].append(r)
                _ = tool
            } else if let n = r.note, let title = notice(n) {
                out.append(Moment(id: r.id, at: r.at, title: title, result: .note, steps: 1))
            }
        }
        for (turn, i) in turnAt {
            let steps = tools[turn, default: []].reversed()           // oldest first: the order she did them
            var verbs: [String] = []
            for s in steps { let v = verb(s.tool ?? ""); if !verbs.contains(v) { verbs.append(v) } }
            let shown = verbs.prefix(2)
            var title = shown.joined(separator: ", then ")
            if verbs.count > 2 { title += ", and more" }
            title = title.prefix(1).uppercased() + title.dropFirst()
            let result: HistoryRow.Result = steps.contains { $0.result == .failed } ? .failed
                : steps.contains { $0.result == .notSure } ? .notSure : .worked
            let first = steps.first!
            out[i] = Moment(id: out[i].id, at: first.at, title: title, result: result, steps: steps.count)
        }
        return out.sorted { $0.at > $1.at }
    }

    /// Notices worth a line of their own; everything else she notes for herself stays hidden.
    static func notice(_ note: String) -> String? {
        switch note {
        case "watch fired": "A watch saw what you asked for"
        case "watch told on the Mac", "watch said on the Mac": "Told you about a watch"
        case "watch call placed": "Called you about a watch"
        case "evening reminder": "Told you what's still pending"
        case "phone: ringing you": "Called your phone"
        case "agent told": "Told you a background job's result"
        default: nil
        }
    }

    /// An action in plain words, as part of a sentence.
    static func verb(_ tool: String) -> String {
        if tool.hasPrefix(Connections.prefix) { return "used a connected service" }
        switch tool {
        case "open": return "opened something"
        case "operate": return "worked in an app"
        case "look", "inspect", "windows", "point": return "looked at the screen"
        case "read_page": return "read a web page"
        case "web_search": return "searched the web"
        case "watch": return "set up a watch"
        case "draw": return "drew on the board"
        case "card": return "showed a card"
        case "notebook", "notes", "save_lesson": return "saved a note"
        case "reminders": return "made a reminder"
        case "calendar": return "checked the calendar"
        case "search_files", "list_files", "read_file": return "looked through files"
        case "write_file": return "wrote a file"
        case "run_command": return "ran a command"
        case "agent": return "started a background job"
        case "memory", "memory.list": return "remembered something"
        case "call_me": return "called you"
        case "contacts", "contacts.list": return "looked up a contact"
        case "mail": return "checked mail"
        case "send_message", "scheduled_message": return "sent a message"
        case "shortcut": return "ran a shortcut"
        case "schedule": return "scheduled something"
        case "type_box": return "asked you to type"
        case "briefing": return "gave a briefing"
        default: return "used " + tool.map { $0 == "_" || $0 == "." ? " " : $0 }.reduce("") { $0 + String($1) }
        }
    }
}
