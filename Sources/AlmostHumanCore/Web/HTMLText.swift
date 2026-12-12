import Foundation

/// Turns a web page's HTML into the text a person would read.
public enum HTMLText {
    private static func re(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.caseInsensitive, .dotMatchesLineSeparators]) }
    private static let dropBlocks = re(#"<(script|style|noscript|svg|nav|footer|header|aside|form|template|iframe)\b[^>]*>.*?</\1\s*>"#)
    private static let comments = re(#"<!--.*?-->"#)
    private static let breaks = re(#"<(br|/p|/div|/li|/h[1-6]|/tr|/section|/article|/blockquote|/pre|/table)\b[^>]*>"#)
    private static let tags = re(#"<[^>]+>"#)
    private static let title = re(#"<title\b[^>]*>(.*?)</title>"#)

    public static func readable(_ whole: String) -> (title: String, text: String) {
        // The patterns below are slow on huge pages with unclosed tags, so only the first 1 MB is read.
        let html = whole.count > 1_000_000 ? String(whole.prefix(1_000_000)) : whole
        let t = first(title, in: html).map { clean(decode($0)) } ?? ""
        var s = replace(comments, in: html, with: " ")
        s = replace(re(#"<head\b[^>]*>.*?</head\s*>"#), in: s, with: " ")
        s = replace(dropBlocks, in: s, with: " ")
        s = replace(breaks, in: s, with: "\n")
        s = replace(tags, in: s, with: " ")
        s = decode(s)
        let lines = s.components(separatedBy: "\n").map(clean).filter { !$0.isEmpty }
        return (t, lines.joined(separator: "\n"))
    }

    /// Text inside a fragment of HTML, on one line.
    public static func inline(_ html: String) -> String { clean(decode(replace(tags, in: html, with: " "))) }

    static func clean(_ s: String) -> String {
        s.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\r" || $0 == "\n" || $0 == "\u{00A0}" }).joined(separator: " ")
    }

    static func decode(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = s
        for (k, v) in ["&nbsp;": " ", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&ndash;": "–", "&mdash;": "—",
                       "&hellip;": "…", "&rsquo;": "’", "&lsquo;": "‘", "&rdquo;": "”", "&ldquo;": "“", "&copy;": "©"] {
            out = out.replacingOccurrences(of: k, with: v)
        }
        let num = re(#"&#(x?)([0-9a-f]+);"#)
        let ns = out as NSString
        var result = "", last = 0
        for m in num.matches(in: out, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let hex = ns.substring(with: m.range(at: 1)) == "x"
            let n = UInt32(ns.substring(with: m.range(at: 2)), radix: hex ? 16 : 10)
            result += n.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? ns.substring(with: m.range)
            last = m.range.location + m.range.length
        }
        result += ns.substring(from: last)
        return result.replacingOccurrences(of: "&amp;", with: "&")
    }

    static func first(_ r: NSRegularExpression, in s: String) -> String? {
        guard let m = r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let g = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[g])
    }

    static func replace(_ r: NSRegularExpression, in s: String, with t: String) -> String {
        r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: t)
    }
}
