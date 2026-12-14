import Foundation

/// Decides, in code, what a shell command needs. A command runs without asking only when every piece
/// of it is a known read-only command with plain arguments; anything else asks the owner first, and
/// commands that touch secrets or need administrator rights are refused.
///
/// An allow-list, not a deny-list: a full shell has too many ways to hide what it really runs
/// (review of M3, BUGS.md #14).
public enum CommandRules {
    static let elevate: Set<String> = ["sudo", "su", "doas"]

    /// Read-only commands that may run without asking.
    static let readOnly: Set<String> = [
        "ls", "pwd", "date", "cal", "df", "du", "whoami", "id", "hostname", "uname", "sw_vers", "uptime", "which", "echo", "printf",
        "wc", "head", "tail", "cat", "grep", "egrep", "fgrep", "rg", "sort", "uniq", "cut", "tr", "file", "stat", "ps", "mdfind", "mdls",
        "system_profiler", "ifconfig", "host", "dig", "nslookup", "diff", "cmp", "basename", "dirname", "realpath", "true", "nproc",
        "vm_stat", "sysctl", "pmset", "top", "ping", "find", "git", "brew", "python3", "python", "node", "ruby", "swift", "xcodebuild",
    ]

    /// Starts the part of a question that is shown on the card and never said out loud.
    static let shownOnly = "\n\nThe exact command: "

    /// What is said out loud: the plain words, without the command.
    public static func aloud(_ question: String) -> String { question.components(separatedBy: shownOnly)[0] }

    /// The yes-or-no question for a command, in words anyone can follow. Worked out here, not by the model, so it
    /// can't be talked into calling a delete something harmless. Anything not understood is said to be so.
    static func question(_ command: String) -> String {
        let meanings: [(Set<String>, String)] = [
            (["rm", "rmdir", "trash"], "delete files"),
            (["mv", "cp"], "move or copy files"),
            (["mkdir", "touch"], "make new files or folders"),
            (["kill", "killall", "pkill"], "close a running app"),
            (["curl", "wget"], "send or fetch something on the internet"),
        ]
        var found = Set<Int>(), unclear = command.contains("$(") || command.contains("`")
        for words in split(command) {
            guard let first = words.first.map({ ($0 as NSString).lastPathComponent }) else { continue }
            if let i = meanings.firstIndex(where: { $0.0.contains(first) }) { found.insert(i) }
            else if first == "osascript" || !readOnly.contains(first) || !readOnlyUse(first, Array(words.dropFirst())) { unclear = true }
        }
        if writesWithRedirect(unquoted(command)) { unclear = true }
        var does = found.sorted().map { meanings[$0].1 }
        let apps = command.matches(of: /application "([A-Za-z ]+)"/).map { String($0.1) }
        if let app = apps.first { does.append("use your \(app) app") }
        if unclear || does.isEmpty { does.append("do something I can't put simply, which could change or delete things") }
        return "Can I run a command on your Mac? It would \(does.joined(separator: ", and ")). Say yes or no, and if you're not sure, say no.\(shownOnly)\(command)"
    }

    public static func classify(_ command: String, folder: String = "~", home: String) -> RiskClass {
        let ask = RiskClass.outward(.riskyCommand, summary: question(command))
        let pieces = split(command)
        let base = PathRules.normalize(expand(folder, home: home), home: home)

        // 1. Refusals, checked on every word first.
        for words in pieces {
            for raw in words {
                let w = expand(raw, home: home)
                guard !w.hasPrefix("-"), !w.contains("://"), !w.isEmpty else { continue }
                let path = w.hasPrefix("/") ? w : base + "/" + w
                if case .block(let r) = PathRules.check(path, mode: .read, home: home).verdict { return .blocked(r) }
            }
            if let first = words.first, elevate.contains((first as NSString).lastPathComponent) {
                return .blocked("I don't run commands as administrator. Run that one yourself.")
            }
            if words.first == "security", words.contains(where: { $0.hasPrefix("find-") && $0.hasSuffix("-password") || $0 == "dump-keychain" }) {
                return .blocked("That reads saved passwords, so I don't run it.")
            }
        }

        // 2. Anything that hides the real command or writes somewhere asks.
        let bare = unquoted(command)
        if command.contains("$(") || command.contains("`") || bare.contains("<(") || bare.contains(">(") { return ask }
        if bare.replacingOccurrences(of: "${HOME}", with: "").replacingOccurrences(of: "$HOME", with: "").contains("$") { return ask }
        if bare.contains(where: { "*?[{".contains($0) }) { return ask }
        if writesWithRedirect(bare) { return ask }
        // zsh runs code from a bracket stuck to a file name ("ls x(+cmd)").
        if bare.contains("(") { return ask }
        if backgrounds(bare) { return ask }

        // 3. Every piece must be a known read-only command used read-only.
        for words in pieces {
            // What a checked redirect leaves behind as its own piece: "/dev/null", or "1" from "2>&1".
            if words == ["/dev/null"] || words.allSatisfy({ $0.allSatisfy(\.isNumber) }) { continue }
            guard let name = words.first, !name.contains("="), readOnly.contains(name) else { return ask }
            if !readOnlyUse(name, Array(words.dropFirst())) { return ask }
            if searchesTooMuch(name, Array(words.dropFirst()), base: base, home: home) { return ask }
        }
        return pieces.isEmpty ? ask : .act
    }

    static func readOnlyUse(_ name: String, _ args: [String]) -> Bool {
        // A one-dash switch bundle ("-Ir") holding any of these letters, or a long switch starting like this.
        func has(_ letters: String, _ long: [String] = []) -> Bool {
            args.contains { a in long.contains { a.hasPrefix($0) } || a.hasPrefix("-") && !a.hasPrefix("--") && a.contains { letters.contains($0) } }
        }
        switch name {
        case "find": return !args.contains { ["-delete", "-exec", "-execdir", "-ok", "-okdir", "-fprint", "-fprint0", "-fprintf", "-fls"].contains($0) }
        case "rg": return !args.contains { $0.hasPrefix("--pre") }   // --pre runs a program on every file
        case "uniq": return args.filter { !$0.hasPrefix("-") }.count <= 1   // a second name is the file it writes
        case "file": return !has("C", ["--compile"])
        case "git":
            guard let sub = args.first, !sub.hasPrefix("-"), !has("", ["--output", "--ext-diff"]) else { return false }
            if sub == "branch" { return !args.contains { $0.hasPrefix("-") && $0 != "-a" && $0 != "-v" && $0 != "-r" } }
            if sub == "remote" { return args.dropFirst().allSatisfy { $0 == "-v" } }
            return ["status", "log", "diff", "show", "rev-parse", "ls-files", "blame", "shortlog", "describe"].contains(sub)
        case "brew": return args.first.map { ["list", "info", "search", "outdated", "config", "--version", "deps", "leaves"].contains($0) } ?? false
        case "python3", "python", "node", "ruby", "swift", "xcodebuild": return args == ["--version"] || args == ["-V"] || args == ["-version"]
        case "sysctl": return !args.contains { $0.contains("=") || $0 == "-w" }
        case "pmset": return args.first == "-g"
        case "top": return args.contains("-l")
        case "ping": return args.contains("-c")
        case "sort": return !has("o", ["--output", "--compress-program"])
        default: return true
        }
    }

    /// A search through a whole tree prints what is in the files, key files too. Fine in a folder the owner named;
    /// over the home folder, its Library or a hidden folder, it asks.
    static func searchesTooMuch(_ name: String, _ args: [String], base: String, home: String) -> Bool {
        let flags = args.filter { $0.hasPrefix("-") }
        let bundle = flags.filter { !$0.hasPrefix("--") }.joined()
        let recursive: Bool
        switch name {
        case "rg": recursive = true
        case "grep", "egrep", "fgrep":
            recursive = bundle.contains("r") || bundle.contains("R") || bundle.contains("d") || flags.contains { $0.contains("recursive") || $0.hasPrefix("--directories") }
        case "diff": recursive = bundle.contains("r") || flags.contains("--recursive")
        default: return false
        }
        guard recursive else { return false }
        var targets = args.filter { !$0.hasPrefix("-") }
        if name != "diff", !flags.contains(where: { $0 == "-e" || $0 == "-f" }), !targets.isEmpty { targets.removeFirst() }   // the word looked for
        // A switch's value ("-t md") can look like the word or a folder, so unless a real path is named, judge where it runs.
        if !targets.contains(where: { $0.contains("/") || [".", "..", "~", "$HOME", "${HOME}"].contains($0) }) { targets.append(base) }
        return targets.contains { t in
            let w = expand(t, home: home)
            let path = PathRules.normalize(w.hasPrefix("/") ? w : base + "/" + w, home: home)
            if path == "/" || path == home || home.hasPrefix(path + "/") { return true }
            guard path.hasPrefix(home + "/") else { return false }
            let inside = path.dropFirst(home.count + 1).split(separator: "/")
            return inside.first == "Library" || inside.contains { $0.hasPrefix(".") }
        }
    }

    /// `>` or `>>` anywhere, except `2>&1`-style copies and output thrown away into /dev/null.
    static func writesWithRedirect(_ bare: String) -> Bool {
        guard let re = try? NSRegularExpression(pattern: #"[0-9&]?>>?\|?\s*(&[0-9-]|[^\s;|&]*)"#) else { return true }
        for m in re.matches(in: bare, range: NSRange(bare.startIndex..., in: bare)) {
            guard let r = Range(m.range(at: 1), in: bare) else { return true }
            let target = String(bare[r])
            if target.hasPrefix("&"), target.count == 2 { continue }
            if target == "/dev/null" { continue }
            return true
        }
        return false
    }

    /// A lone `&` (a job left running), not `&&` or a `2>&1` copy.
    static func backgrounds(_ bare: String) -> Bool {
        let s = Array(bare)
        for (i, c) in s.enumerated() where c == "&" {
            let prev = i > 0 ? s[i - 1] : " ", next = i + 1 < s.count ? s[i + 1] : " "
            if prev == "&" || next == "&" || prev == ">" || next == ">" { continue }
            return true
        }
        return false
    }

    // MARK: splitting

    /// Words of each piece of the command, quotes removed.
    static func split(_ command: String) -> [[String]] {
        var pieces: [[String]] = [], words: [String] = [], word = "", quote: Character?, hasWord = false
        func endWord() { if hasWord { words.append(word) }; word = ""; hasWord = false }
        func endPiece() { endWord(); if !words.isEmpty { pieces.append(words) }; words = [] }
        var chars = Array(command)[...]
        while let c = chars.popFirst() {
            if let q = quote {
                if c == q { quote = nil } else if c == "\\" && q == "\"", let n = chars.popFirst() { word.append(n) } else { word.append(c) }
                continue
            }
            switch c {
            case "'", "\"": quote = c; hasWord = true
            case "\\": if let n = chars.popFirst() { word.append(n); hasWord = true }
            case " ", "\t": endWord()
            case ";", "|", "&", "\n", "`", "(", ")", "<", ">": endPiece()
            case "$" where chars.first == "(": endPiece()
            default: word.append(c); hasWord = true
            }
        }
        endPiece()
        return pieces
    }

    /// The command with quoted text blanked out, so separators inside quotes don't count.
    static func unquoted(_ command: String) -> String {
        var out = "", quote: Character?, escaped = false
        for c in command {
            if escaped { out.append("_"); escaped = false; continue }
            if let q = quote { if c == q { quote = nil; out.append(c) } else { out.append("_") }; continue }
            if c == "\\" { escaped = true; out.append("_"); continue }
            if c == "'" || c == "\"" { quote = c }
            out.append(c)
        }
        return out
    }

    static func expand(_ w: String, home: String) -> String {
        var s = w
        for v in ["${HOME}", "$HOME"] where s.hasPrefix(v) { s = home + s.dropFirst(v.count) }
        if s == "~" || s.hasPrefix("~/") { s = home + s.dropFirst() }
        return s
    }
}
