import Foundation
import AlmostHumanCore

/// What a mail watch reads from Apple Mail: the newest inbox messages, and one message's text. Reads only.
public enum MailWatch {
    public struct Message: Sendable, Equatable {
        public let id: String
        public let sender: String
        public let subject: String
        public let received: Date
    }

    /// The 50 newest inbox messages, each with how many seconds ago it came (no date text, so no locale trouble).
    static let newest = """
    on run argv
        set out to ""
        tell application "Mail"
            set msgs to messages of inbox
            set k to 50
            if (count of msgs) < k then set k to count of msgs
            repeat with i from 1 to k
                set m to item i of msgs
                set ago to ((current date) - (date received of m)) as integer
                set out to out & (id of m) & tab & (sender of m) & tab & (subject of m) & tab & ago & linefeed
            end repeat
        end tell
        return out
    end run
    """

    /// Messages received after `since`, newest first.
    public static func newMessages(since: Date, now: Date = Date()) async throws -> [Message] {
        fresh(parse(try await Script.run(newest, args: []), now: now), since: since)
    }

    /// The 50 newest inbox messages, new or not.
    public static func recent(now: Date = Date()) async throws -> [Message] {
        parse(try await Script.run(newest, args: []), now: now)
    }

    /// A message's time is worked out from whole seconds ago, so it can drift a little between looks:
    /// one already seen must not come back as new.
    public static func fresh(_ messages: [Message], since: Date) -> [Message] {
        messages.filter { $0.received > since.addingTimeInterval(5) }
    }

    static func parse(_ out: String, now: Date) -> [Message] {
        out.split(separator: "\n").compactMap { line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 4, let ago = Double(f[3].trimmingCharacters(in: .whitespaces)) else { return nil }
            return Message(id: f[0], sender: f[1], subject: f[2], received: now.addingTimeInterval(-ago))
        }
    }

    /// The start of one message's text, for the call.
    public static func text(id: String) async throws -> String {
        guard Int(id) != nil else { return "" }
        let all = try await Script.run(NotesMail.mailRead, args: [id])
        let body = all.components(separatedBy: "\n\n").dropFirst().joined(separator: "\n\n")
        return String(body.prefix(6000))
    }

    /// The mail as she reads it on the phone: the reply only (no quoted older mail), links and addresses named
    /// rather than spelled, odd marks dropped, in short pieces that end between words. About a minute and a half at most.
    public static func forReading(_ body: String, limit: Int = 1500) -> [String] {
        var kept: [String] = []
        for raw in body.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.range(of: #"^(on .{0,200} wrote:|-+ ?original message ?-+|-+ ?forwarded message ?-+|from: .*|sent from my .*)$"#,
                          options: [.regularExpression, .caseInsensitive]) != nil { break }
            if line.isEmpty || line.hasPrefix(">") { continue }
            kept.append(line.last.map { ".!?,:;".contains($0) } == true ? line : line + ".")
        }
        var t = kept.joined(separator: " ")
        t = t.replacingOccurrences(of: #"(https?://|www\.)\S+"#, with: "a link", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: #"\S+@\S+\.[A-Za-z]{2,}"#, with: "an email address", options: .regularExpression)
        t = String(t.map { $0.isLetter || $0.isNumber || $0.isWhitespace || ".,!?'’:;-()&%$£€/".contains($0) ? $0 : " " })
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+([.,!?:;])"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"([.!?])[.,]+"#, with: "$1", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)

        // Sentences, then sentences too long for one breath split between words.
        var parts: [String] = []
        for sentence in t.components(separatedBy: ". ").enumerated().map({ $0.offset < t.components(separatedBy: ". ").count - 1 ? $0.element + "." : $0.element }) {
            let s = sentence.trimmingCharacters(in: .whitespaces)
            if s.isEmpty { continue }
            if s.count <= 180 { parts.append(s); continue }
            var chunk = ""
            for word in s.split(separator: " ") {
                if chunk.count + word.count + 1 > 180, !chunk.isEmpty { parts.append(chunk); chunk = "" }
                chunk += chunk.isEmpty ? String(word) : " " + word
            }
            if !chunk.isEmpty { parts.append(chunk) }
        }
        // Short sentences go together, so she doesn't stop after every few words.
        var pieces: [String] = [], total = 0
        for p in parts {
            if total + p.count > limit { pieces.append("That's the start of it. The rest is in your mail."); return pieces }
            total += p.count + 1
            if let last = pieces.last, last.count + p.count + 1 <= 180 { pieces[pieces.count - 1] = last + " " + p } else { pieces.append(p) }
        }
        return pieces
    }

    /// The first two sentences, for saying on the phone.
    public static func gist(_ text: String) -> String {
        let text = forReading(text).joined(separator: " ")
        var out = "", n = 0
        for s in text.split(separator: ".", omittingEmptySubsequences: true) where n < 2 {
            out += s.trimmingCharacters(in: .whitespaces) + ". "; n += 1
        }
        return String(out.trimmingCharacters(in: .whitespaces).prefix(300))
    }
}
