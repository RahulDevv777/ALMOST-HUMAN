import Foundation

public enum Verdict: Sendable, Equatable {
    case allow
    case ask(String)
    case block(String)

    public var isBlock: Bool { if case .block = self { return true }; return false }
}

public enum AccessMode: Sendable, Equatable {
    case read
    case readRecursive
    case write(exists: Bool)
}

/// Which files Almost Human may read or change. Every rule is checked on the path as given and on where it
/// really leads once symlinks are followed, so a link in a harmless folder can't reach a secret.
public enum PathRules {
    /// A file the way a person says it: its name and the folder it's in, not a path.
    static func spoken(_ path: String) -> String {
        let p = path as NSString
        let folder = (p.deletingLastPathComponent as NSString).lastPathComponent
        return folder.isEmpty || folder == "/" || folder == "~" ? p.lastPathComponent : "\(p.lastPathComponent) in your \(folder) folder"
    }

    // Keys, tokens, passwords, cookies, keychains, shell history: never read, never written.
    private static let secret = patterns([
        #"(^|/)\.ssh(/|$)"#, #"(^|/)\.gnupg(/|$)"#, #"(^|/)\.aws(/|$)"#, #"(^|/)\.kube/config$"#,
        #"(^|/)\.docker/config\.json$"#, #"(^|/)\.netrc$"#, #"(^|/)\.npmrc$"#, #"(^|/)\.pypirc$"#,
        #"(^|/)\.git-credentials$"#, #"(^|/)\.config/(gh|gcloud)(/|$)"#, #"(^|/)Library/(Keychains|Cookies)(/|$)"#,
        #"(^|/)(Cookies|Login Data|Web Data)(-journal)?$"#, #"(^|/)\.env(\.[^/]*)?$"#,
        #"\.(pem|p12|pfx|key|keystore)$"#, #"(^|/)id_(rsa|ed25519|ecdsa)(\.pub)?$"#,
        #"(^|/)\.(zsh|bash)_history$"#, #"(^|/)Library/Application Support/Almost Human/secrets"#,
        // Files whose names say they hold secrets, wherever they are (backup codes, password lists, seed phrases).
        #"(^|/)[^/]*(backup|recovery)[ _-]?(codes?|keys?)[^/]*$"#,
        #"(^|/)(my[ _-]?)?passwords?([ _-]?(list|export|backup))?\.(txt|csv|md|rtf|json|xlsx?|numbers|docx?|pdf)$"#,
        // Browser and command-line tool logins.
        #"(^|/)Firefox/Profiles/[^/]+/(logins\.json|key[34]\.db|cookies\.sqlite)$"#,
        #"(^|/)\.config/[^/]+/([^/]*(token|credential)[^/]*|auth\.json|hosts\.ya?ml)$"#,
        #"(^|/)[^/]*(^|[^a-z0-9])2fa([^a-z0-9]|$)[^/]*$"#, #"(^|/)[^/]*(seed[ _-]?phrase|mnemonic)[^/]*$"#,
    ])
    // Other apps' private data: never read.
    private static let privateData = patterns([
        #"(^|/)Library/(Containers|Group Containers|Mail|Messages|Safari|Calendars)(/|$)"#,
        #"(^|/)Pictures/Photos Library\.photoslibrary(/|$)"#,
    ])
    // Startup files, settings, apps and Almost Human's own data: never written by a tool.
    private static let noWrite = patterns([
        #"(^|/)\.(zshrc|zprofile|zshenv|zlogin|zlogout|bashrc|bash_profile|bash_login|profile)$"#,
        #"(^|/)Library/(LaunchAgents|LaunchDaemons|Preferences)(/|$)"#, #"(^|/)\.gitconfig$"#,
        #"\.app(/|$)"#, #"(^|/)Library/Application Support/Almost Human(/|$)"#,
        // The user's dropped material and instructions in the notes folder: Almost Human reads them, never changes them.
        #"(^|/)Documents/Almost Human Notes/(raw(/|$)|RULES\.md$)"#,
    ])

    private static func patterns(_ list: [String]) -> [NSRegularExpression] {
        list.map { try! NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }
    }

    public static func check(_ path: String, mode: AccessMode, home: String, readOnly: [String] = []) -> (verdict: Verdict, resolved: String) {
        let abs = normalize(path, home: home)
        // Also judged with trailing spaces trimmed from every name, so "id_rsa " counts as id_rsa (review M4).
        let trimmed = "/" + abs.split(separator: "/").map { $0.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression) }.joined(separator: "/")
        let both = Array(Set([abs, resolved(abs), trimmed])).sorted()
        let realHome = resolved(normalize(home, home: home))
        func rel(_ p: String) -> String {
            for h in [normalize(home, home: home), realHome] where p.hasPrefix(h + "/") { return String(p.dropFirst(h.count + 1)) }
            return p
        }
        func hit(_ list: [NSRegularExpression]) -> Bool {
            both.contains { p in list.contains { re in matches(re, rel(p)) || matches(re, p) } }
        }
        let real = resolved(abs)
        func done(_ v: Verdict) -> (verdict: Verdict, resolved: String) { (v, real) }

        if hit(secret) { return done(.block("\(path) holds passwords or keys, so I never touch it.")) }

        switch mode {
        case .read, .readRecursive:
            if hit(privateData) { return done(.block("\(path) is another app's private data.")) }
            if mode == .readRecursive {
                // The whole home folder may be searched (owner, 2026-12-02); the disk root and Library may not.
                let broad = ["/", "/Users", "/System", "/Library", normalize(home, home: home) + "/Library", realHome + "/Library"]
                if both.contains(where: broad.contains) {
                    return done(.block("Searching all of \(path) is too broad. Pick a specific folder."))
                }
            }
            return done(.allow)
        case .write(let exists):
            let ro = readOnly.flatMap { d -> [String] in let n = normalize(d, home: home); return [n, resolved(n)] }
            if both.contains(where: { p in ro.contains { p == $0 || p.hasPrefix($0 + "/") } }) {
                return done(.block("That folder is read-only."))
            }
            if hit(noWrite) { return done(.block("\(path) is protected (startup files, settings or apps), so I won't change it.")) }
            let roots = [normalize(home, home: home), realHome, "/tmp", "/private/tmp",
                         resolved(normalize(NSTemporaryDirectory(), home: home))]
            guard both.allSatisfy({ p in roots.contains { p.hasPrefix($0 + "/") } }) else {
                return done(.block("I only write inside your home folder, not \(path)."))
            }
            return done(exists ? .ask("You've already got \(spoken(rel(abs))). Shall I replace what's in it?") : .allow)
        }
    }

    /// `~` and relative paths made absolute against `home`, with `.` and `..` removed.
    public static func normalize(_ path: String, home: String) -> String {
        let p = path.trimmingCharacters(in: .whitespacesAndNewlines)
        let full: String
        if p == "~" { full = home }
        else if p.hasPrefix("~/") { full = home + "/" + p.dropFirst(2) }
        else if p.hasPrefix("/") { full = p }
        else { full = home + "/" + p }
        var parts: [Substring] = []
        for c in full.split(separator: "/") {
            if c == "." || c.isEmpty { continue }
            if c == ".." { _ = parts.popLast() } else { parts.append(c) }
        }
        return withRealSpaces("/" + parts.joined(separator: "/"), raw: path)
    }

    /// Folder and file names can end in spaces ("Project Alpha "), which the trimming above or the model may
    /// drop. Where a name doesn't exist but the same name with trailing spaces does, that one is used (BUGS #24).
    static func withRealSpaces(_ abs: String, raw: String) -> String {
        let fm = FileManager.default
        if fm.fileExists(atPath: abs) { return abs }
        var out = ""
        for part in abs.split(separator: "/", omittingEmptySubsequences: true) {
            var name = out + "/" + part
            if !fm.fileExists(atPath: name) {
                for pad in [" ", "  "] where fm.fileExists(atPath: name + pad) { name += pad; break }
            }
            out = name
        }
        return out.isEmpty ? "/" : out
    }

    /// Where an absolute path really leads, following symlinks. For a path that doesn't exist yet,
    /// its nearest existing folder is resolved and the rest appended.
    public static func resolved(_ abs: String) -> String { resolved(abs, depth: 0) }

    private static func resolved(_ abs: String, depth: Int) -> String {
        var head = abs, tail: [String] = []
        while true {
            // A link whose target doesn't exist yet (realpath fails on it): follow it by hand, so a
            // write can't escape through a dangling link.
            if depth < 20, realpath(head, nil) == nil,
               let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: head) {
                let parent = (head as NSString).deletingLastPathComponent
                let target = dest.hasPrefix("/") ? dest : parent + "/" + dest
                let base = resolved(normalize(target, home: "/"), depth: depth + 1)
                return tail.isEmpty ? base : base + "/" + tail.joined(separator: "/")
            }
            if let r = realpath(head, nil) {
                defer { free(r) }
                let base = String(cString: r)
                return tail.isEmpty ? base : (base == "/" ? "" : base) + "/" + tail.joined(separator: "/")
            }
            let up = (head as NSString).deletingLastPathComponent
            if up == head || up.isEmpty { return abs }
            tail.insert((head as NSString).lastPathComponent, at: 0)
            head = up
        }
    }

    private static func matches(_ re: NSRegularExpression, _ s: String) -> Bool {
        re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }
}
