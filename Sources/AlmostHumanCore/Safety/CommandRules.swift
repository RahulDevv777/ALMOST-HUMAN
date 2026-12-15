import Foundation

/// Decides, in code, what a shell command needs. Owner's rule (2026-12-15, again that day): she asks only before
/// something is deleted or sent. Everything else runs. Still refused, never asked: administrator rights, saved passwords,
/// secret and protected files (PathRules), and wildcards or whole-home searches that could reach them.
///
/// Anything that hides what it runs (code fed to a shell, a program or script she can't read first) still asks, because
/// it could delete (review of M3, BUGS.md #14).
public enum CommandRules {
    static let elevate: Set<String> = ["sudo", "su", "doas"]

    /// Starts the part of a question that is shown on the card and never said out loud.
    static let shownOnly = "\n\nThe exact command: "

    /// What is said out loud: the plain words, without the command.
    public static func aloud(_ question: String) -> String { question.components(separatedBy: shownOnly)[0] }

    /// What a command would do that needs a yes, in words anyone can follow.
    enum Needs: Int, Comparable {
        case delete, overwrite, send, power, unreadable
        static func < (a: Needs, b: Needs) -> Bool { a.rawValue < b.rawValue }
        var words: String {
            switch self {
            case .delete: "delete files"
            case .overwrite: "write over a file you already have"
            case .send: "send something off your Mac"
            case .power: "turn off or restart your Mac"
            case .unreadable: "run code I can't read first, which could change or delete things"
            }
        }
    }

    /// The yes-or-no question for a command. Worked out here, not by the model, so it can't be talked into calling a
    /// delete something harmless.
    static func question(_ command: String, _ needs: Set<Needs>) -> String {
        var does = needs.sorted().map(\.words)
        let apps = command.matches(of: /application "([A-Za-z ]+)"/).map { String($0.1) }
        if let app = apps.first { does.append("use your \(app) app") }
        return "Can I run a command on your Mac? It would \(does.joined(separator: ", and ")). Say yes or no, and if you're not sure, say no.\(shownOnly)\(command)"
    }

    public static func classify(_ command: String, folder: String = "~", home: String) -> RiskClass {
        let pieces = split(command)
        guard !pieces.isEmpty else { return .blocked("There's no command there.") }
        let base = PathRules.normalize(expand(folder, home: home), home: home)

        // 1. Refusals, checked on every word first.
        for words in pieces {
            for raw in words {
                let w = expand(raw, home: home)
                guard !w.hasPrefix("-"), !w.contains("://"), !w.isEmpty else { continue }
                let path = w.hasPrefix("/") ? w : base + "/" + w
                if case .block(let r) = PathRules.check(path, mode: .read, home: home).verdict { return .blocked(r) }
                if w.contains(where: { "*?[{".contains($0) }), let why = wildcardReachesSecrets(w, base: base, home: home) { return .blocked(why) }
            }
            if let first = program(words).first, elevate.contains((first as NSString).lastPathComponent) {
                return .blocked("I don't run commands as administrator. Run that one yourself.")
            }
            if words.first == "security", words.contains(where: { $0.hasPrefix("find-") && $0.hasSuffix("-password") || $0 == "dump-keychain" }) {
                return .blocked("That reads saved passwords, so I don't run it.")
            }
            let run = program(words)
            if let name = run.first, searchesTooMuch(name, Array(run.dropFirst()), base: base, home: home) {
                return .blocked("That would search through your whole home folder, key files too. Tell me which folder to look in.")
            }
        }
        // Nothing is ever written into a protected place, even added to the end (a login file runs at every start).
        let dirs = places(pieces, base: base, home: home)
        for t in writeTargets(command, pieces: pieces) + appendTargets(command) {
            for path in resolve(t, in: dirs, home: home) where path != "/dev/null" {
            if case .block(let r) = PathRules.check(path, mode: .write(exists: FileManager.default.fileExists(atPath: path)), home: home).verdict { return .blocked(r) }
            }
        }
        // Commands run inside this one are judged like it.
        for inner in innerCommands(command) where !inner.isEmpty {
            let r = classify(inner, folder: folder, home: home)
            if r != .act { return r }
        }

        // 2. Only deleting, writing over and sending ask; and what can't be read first, because it could delete.
        var needs = needs(command, pieces: pieces, base: base, home: home)
        // Owner, 2026-12-15: only sending and deleting ask (and turning the Mac off, which loses unsaved work like a
        // delete). Writing over a file and code she can't read first now just run, except code fetched from the
        // internet and run at once, which is how a web page could try to make her delete things.
        needs.remove(.overwrite)
        if needs.contains(.unreadable), !hidesCode(command, pieces: pieces) { needs.remove(.unreadable) }
        return needs.isEmpty ? .act : .outward(.riskyCommand, summary: question(command, needs))
    }

    /// Code that is hidden on purpose or comes from outside: piped into a shell, scrambled, fed from the internet or a
    /// download, run from a variable, or set to run again later on its own. Still asks (owner, 2026-12-15: deleting asks,
    /// and this is how a web page could make her delete things without it showing).
    static func hidesCode(_ command: String, pieces: [[String]]) -> Bool {
        let c = command.lowercased()
        if ["curl", "wget", "http://", "https://", "/downloads/", "~/downloads", "base64", "<(", ">(", "--pre", "--compress-program"].contains(where: c.contains) { return true }
        let bare = unquoted(command)
        let runners = (shells.union(interpreters).union(["eval", "source"])).joined(separator: "|")
        if bare.range(of: #"\|\s*(env\s+|exec\s+|command\s+|nice\s+)*(/[^\s]*/)?("# + runners + #")(\s|$)"#, options: .regularExpression) != nil { return true }
        if bare.range(of: #"[^\s;|&(]\("#, options: .regularExpression) != nil, !bare.contains("$(") { return true }
        for words in pieces {
            let run = program(words)
            guard let first = run.first else { continue }
            let name = (first as NSString).lastPathComponent.lowercased()
            if first.hasPrefix("$") || ["eval", "source", ".", "launchctl", "crontab", "at"].contains(name) { return true }
            // A script file: what it does isn't in the command, so it could delete. Asks (owner, 2026-12-16). Code written
            // out in the command itself ("python3 -c ...") can be read, and a module (-m) is not a file.
            let args = Array(run.dropFirst())
            if shells.union(interpreters).contains(name), !args.contains(where: { ["-c", "-e", "-m", "--eval"].contains($0) }),
               args.contains(where: { !$0.hasPrefix("-") }) { return true }
            if ["./", "../", "~/", "/Users/", "/tmp/", "/private/"].contains(where: first.hasPrefix) { return true }
        }
        return false
    }

    /// Words that only run the next one ("env FOO=1 nohup python3 x.py" runs python3).
    static let wrappers: Set<String> = ["env", "nohup", "nice", "time", "timeout", "gtimeout", "caffeinate", "exec", "command", "builtin", "stdbuf", "arch", "xcrun"]
    static func program(_ words: [String]) -> [String] {
        var w = words[...]
        while let first = w.first, wrappers.contains((first as NSString).lastPathComponent) {
            let name = (first as NSString).lastPathComponent
            w = w.dropFirst()
            // Their own flags and values: "nice -n 5", "timeout 10", "env A=1", "arch -arm64".
            while let a = w.first, a.hasPrefix("-") || a.contains("=") && !a.hasPrefix("/") || ((name == "timeout" || name == "gtimeout") && Double(a.trimmingCharacters(in: CharacterSet(charactersIn: "smhd"))) != nil) {
                w = w.dropFirst()
                if ["-n", "-u", "-t", "-s", "-k", "-w"].contains(a), let v = w.first, !v.hasPrefix("-") , name != "command" { w = w.dropFirst() }
            }
        }
        return Array(w)
    }
    /// Folders a command moves into with cd, so "cd X && echo hi > notes.txt" is judged in X too.
    static func places(_ pieces: [[String]], base: String, home: String) -> [String] {
        var out = [base]
        for words in pieces {
            let p = program(words)
            guard p.first == "cd" || p.first == "pushd", let d = p.dropFirst().first(where: { !$0.hasPrefix("-") }) else { continue }
            let w = expand(d, home: home)
            out.append(PathRules.normalize(w.hasPrefix("/") ? w : base + "/" + w, home: home))
        }
        return out
    }
    /// Where a name can land: as given if absolute, else in the folder and each folder cd went to.
    static func resolve(_ t: String, in places: [String], home: String) -> [String] {
        let w = expand(t, home: home)
        if w.hasPrefix("/") { return [PathRules.normalize(w, home: home)] }
        return places.map { PathRules.normalize($0 + "/" + w, home: home) }
    }
    /// Programs run from a system folder; anything else given by its path is a script that can't be read first.
    static let systemFolders = ["/bin/", "/usr/bin/", "/sbin/", "/usr/sbin/", "/opt/homebrew/bin/", "/usr/local/bin/", "/System/"]
    /// Tools that run a project's own code or install scripts.
    static let projectRunners: Set<String> = ["make", "gmake", "npx", "bunx", "pnpx", "just", "rake", "gradle", "mvn"]
    static let installers: Set<String> = ["npm", "yarn", "pnpm", "bun", "pip", "pip3", "pipx", "uv", "gem", "cargo", "go", "swift", "poetry", "composer"]
    static let installVerbs: Set<String> = ["install", "i", "ci", "add", "run", "exec", "start", "test", "build", "x", "dlx", "sync"]
    static let deleteWords: Set<String> = ["rm", "rmdir", "unlink", "shred", "srm", "trash", "dd", "truncate", "-delete", "--delete",
                                          "--delete-after", "--delete-before", "--remove-source-files", "uninstall", "rmtree", "delete"]
    /// Commands that only measure or name files, never print what is inside them.
    static let measuring: Set<String> = ["du", "ls", "wc", "stat", "file", "md5", "shasum", "basename", "dirname", "echo", "printf", "mdls", "test"]
    static let shells: Set<String> = ["sh", "bash", "zsh", "fish", "dash", "ksh", "csh", "tcsh"]
    static let interpreters: Set<String> = ["python", "python3", "perl", "ruby", "node", "php", "osascript", "lua"]

    static func needs(_ command: String, pieces: [[String]], base: String, home: String) -> Set<Needs> {
        var out = Set<Needs>()
        // Every word anywhere, quotes, variables and brackets taken apart: a delete hidden in a string still counts.
        let tokens = Set(command.lowercased().split(whereSeparator: { " \t\n;|&()`$\"'=<>+{}:,".contains($0) }).map { ($0 as Substring).split(separator: "/").last.map(String.init) ?? "" })
        if !tokens.isDisjoint(with: deleteWords) { out.insert(.delete) }
        let bare = unquoted(command)
        // Fed through a pipe into a shell or a language: what runs isn't on the line.
        let runners = (shells.union(interpreters).union(["eval", "source"])).joined(separator: "|")
        if bare.range(of: #"\|\s*(env\s+|exec\s+|command\s+|nice\s+)*(/[^\s]*/)?("# + runners + #")(\s|$)"#, options: .regularExpression) != nil { out.insert(.unreadable) }
        if bare.contains("<(") || bare.contains(">(") { out.insert(.unreadable) }
        // A bracket stuck to a word is a zsh glob qualifier, which can run code ("ls x(+cmd)").
        if bare.range(of: #"[^\s;|&(]\("#, options: .regularExpression) != nil, !bare.contains("$(") { out.insert(.unreadable) }
        let dirs = places(pieces, base: base, home: home)
        for t in writeTargets(command, pieces: pieces) {
            for path in resolve(t, in: dirs, home: home) where path != "/dev/null" {
                var folder: ObjCBool = false
                // A folder is where a move lands, not something written over (the names inside are checked on their own).
                if FileManager.default.fileExists(atPath: path, isDirectory: &folder), !folder.boolValue { out.insert(.overwrite) }
            }
        }
        for whole in split(withoutRedirects(command)) {
            let words = program(whole)
            guard let first = words.first else { if whole.count > 1 { out.insert(.unreadable) }; continue }
            let name = (first as NSString).lastPathComponent.lowercased()
            let args = Array(words.dropFirst())
            if first.hasPrefix("$") { out.insert(.unreadable) }
            // A script given by its path ("./setup.sh", "~/Downloads/x.command"): what it does can't be read first.
            if first.contains("/"), !systemFolders.contains(where: { expand(first, home: home).hasPrefix($0) }) { out.insert(.unreadable) }
            if projectRunners.contains(name) { out.insert(.unreadable) }
            if installers.contains(name), let verb = args.first(where: { !$0.hasPrefix("-") }), installVerbs.contains(verb) { out.insert(.unreadable) }
            if (shells.contains(name) || interpreters.contains(name)) && args.isEmpty { out.insert(.unreadable) }
            switch name {
            case "mail", "mailx", "sendmail", "mutt": out.insert(.send)
            case "eval", "source", ".": out.insert(.unreadable)
            case "xargs":
                // Run on every name it's given: fine for a command that only measures, not one that prints what's inside.
                let run = args.enumerated().first { i, a in !a.hasPrefix("-") && !(i > 0 && ["-n", "-I", "-P", "-L", "-s", "-d", "-E"].contains(args[i - 1])) }?.element
                if !measuring.contains(run.map { ($0 as NSString).lastPathComponent } ?? "") { out.insert(.unreadable) }
            case _ where shells.contains(name):
                // "bash -c '…'" is judged by its words (above); a script file can't be read first.
                if !args.contains("-c"), args.contains(where: { !$0.hasPrefix("-") }) { out.insert(.unreadable) }
            case _ where interpreters.contains(name) && name != "osascript":
                let code = args.firstIndex(where: { $0 == "-c" || $0 == "-e" }).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
                if let code {
                    // Deleting in code is a delete; running other commands or fetching from the internet hides what runs.
                    if code.range(of: #"remove|unlink|rmtree|rmdir|truncate|delete"#, options: .regularExpression) != nil { out.insert(.delete) }
                    if code.range(of: #"rename|replace|write|open\(.*['\"][wa]|system|popen|subprocess|exec|spawn|child_process|fs\.|urlopen|requests\.|fetch\("#, options: .regularExpression) != nil { out.insert(.unreadable) }
                } else if !args.isEmpty, !args.allSatisfy({ ["--version", "-V", "-version"].contains($0) }) { out.insert(.unreadable) }
            case "osascript":
                if tokens.contains("delete") || tokens.contains("trash") || tokens.contains("empty") { out.insert(.delete) }
                if tokens.contains("send") || tokens.contains("reply") || tokens.contains("forward") { out.insert(.send) }
                if tokens.contains("script") { out.insert(.unreadable) }
                // "osascript file.scpt": a script file, not words on the line.
                let lines = Set(args.indices.filter { $0 > 0 && args[$0 - 1] == "-e" })
                if args.indices.contains(where: { !args[$0].hasPrefix("-") && !lines.contains($0) }) { out.insert(.unreadable) }
            case "find":
                for (i, a) in args.enumerated() where ["-exec", "-execdir", "-ok", "-okdir"].contains(a) {
                    let run = i + 1 < args.count ? (args[i + 1] as NSString).lastPathComponent : ""
                    if !measuring.contains(run) { out.insert(.unreadable) }
                }
            case "git":
                let all = Set(args)
                if all.contains("push") { out.insert(.send) }
                if all.contains("clean") || all.contains("--hard") || (all.contains("branch") && (all.contains("-D") || all.contains("-d")))
                    || ((all.contains("checkout") || all.contains("restore")) && (all.contains(".") || all.contains("--")))
                    // Putting a file back as it was throws away its changes; checking out a branch doesn't.
                    || (all.contains("restore") && !all.contains("--staged"))
                    || (all.contains("checkout") && args.contains(where: { a in !a.hasPrefix("-") && a != "checkout" && dirs.contains(where: { FileManager.default.fileExists(atPath: PathRules.normalize($0 + "/" + expand(a, home: home), home: home)) }) }))
                    || (all.contains("stash") && (all.contains("drop") || all.contains("clear"))) { out.insert(.delete) }
            case "gh":
                if !args.contains(where: { ["view", "list", "status", "diff", "checks", "--version", "auth"].contains($0) }) || args.contains("create") || args.contains("comment") || args.contains("merge") { out.insert(.send) }
            case "curl":
                if args.contains(where: { a in ["-d", "-F", "-T", "--data", "--form", "--upload-file", "--json"].contains(where: { a == $0 || a.hasPrefix($0 + "=") || a.hasPrefix("--data") }) })
                    || zip(args, args.dropFirst()).contains(where: { ($0 == "-X" || $0 == "--request") && ["POST", "PUT", "DELETE", "PATCH"].contains($1.uppercased()) }) { out.insert(.send) }
            case "wget":
                if args.contains(where: { $0.hasPrefix("--post") || $0.hasPrefix("--method") || $0.hasPrefix("--body") }) { out.insert(.send) }
            case "scp", "sftp", "ftp", "nc", "ncat", "telnet": out.insert(.send)
            case "rsync":
                if args.dropFirst().contains(where: { !$0.hasPrefix("-") && !$0.hasPrefix("/") && !$0.hasPrefix("~") && $0.contains(":") }) { out.insert(.send) }
            case "sed", "perl":
                if args.contains(where: { $0 == "-i" || ($0.hasPrefix("-") && !$0.hasPrefix("--") && $0.contains("i") && name == "sed") || $0.hasPrefix("-pi") || $0.hasPrefix("--in-place") }) { out.insert(.overwrite) }
            case "shutdown", "reboot", "halt", "poweroff": out.insert(.power)
            case "crontab":
                if args.contains(where: { $0.hasPrefix("-") && $0.contains("r") }) { out.insert(.delete) }
                else if args.contains(where: { !$0.hasPrefix("-") }) || args.contains("-e") { out.insert(.unreadable) }
            case "launchctl":
                if args.contains(where: { ["load", "bootstrap", "submit", "kickstart"].contains($0) }) { out.insert(.unreadable) }
                if args.contains(where: { ["unload", "bootout", "remove"].contains($0) }) { out.insert(.delete) }
            case "mv":
                // Into the Trash is deleting, the same as her own delete.
                if let dest = args.last(where: { !$0.hasPrefix("-") }), expand(dest, home: home).contains("/.Trash") { out.insert(.delete) }
            case "diskutil":
                if args.contains(where: { $0.lowercased().hasPrefix("erase") || $0.lowercased().hasPrefix("partition") || $0.lowercased() == "reformat" }) { out.insert(.delete) }
            case "open":
                let runs: Set<String> = ["command", "sh", "tool", "pkg", "mpkg", "workflow", "terminal"]
                if args.contains(where: { runs.contains(($0 as NSString).pathExtension.lowercased()) }) { out.insert(.unreadable) }
            case "rg":
                if args.contains(where: { $0.hasPrefix("--pre") }) { out.insert(.unreadable) }
            case "sort":
                if args.contains(where: { $0.hasPrefix("--compress-program") }) { out.insert(.unreadable) }
            default: break
            }
        }
        return out
    }

    /// The files a command would write to, from redirects and from what common commands write.
    static func writeTargets(_ command: String, pieces: [[String]]) -> [String] {
        var out: [String] = []
        // Redirects that write over: ">" and ">|" and "&>", not ">>" (adds to the end) or a copy like "2>&1".
        let bare = unquoted(command)
        if let re = try? NSRegularExpression(pattern: #"(?<![>])(?:[0-9&]?>\|?)(?![>&])\s*([^\s;|&<>]+)"#) {
            for m in re.matches(in: bare, range: NSRange(bare.startIndex..., in: bare)) {
                guard let r = Range(m.range(at: 1), in: bare) else { continue }
                // Read the name from the command itself: quotes were blanked in `bare`.
                if let real = Range(m.range(at: 1), in: command) { out.append(String(command[real]).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))) } else { out.append(String(bare[r])) }
            }
        }
        for words in pieces {
            guard let first = words.first else { continue }
            let name = (first as NSString).lastPathComponent
            let args = Array(words.dropFirst())
            let plain = args.filter { !$0.hasPrefix("-") }
            func value(after flags: [String]) -> [String] {
                var v: [String] = []
                for (i, a) in args.enumerated() {
                    for f in flags {
                        if a == f, i + 1 < args.count { v.append(args[i + 1]) }
                        else if f.hasPrefix("--"), a.hasPrefix(f + "=") { v.append(String(a.dropFirst(f.count + 1))) }
                    }
                }
                return v
            }
            switch name {
            case "tee": if !args.contains(where: { $0 == "-a" || $0 == "--append" }) { out += plain }
            case "sort":
                out += value(after: ["--output"])
                // "-o file", "-uo file", "-ofile".
                for (i, a) in args.enumerated() where a.hasPrefix("-") && !a.hasPrefix("--") {
                    guard let o = a.firstIndex(of: "o") else { continue }
                    let rest = a[a.index(after: o)...]
                    if !rest.isEmpty { out.append(String(rest)) } else if i + 1 < args.count { out.append(args[i + 1]) }
                }
            case "uniq": if plain.count > 1 { out.append(plain[1]) }
            case "git": out += value(after: ["--output"])
            case "find": out += value(after: ["-fprint", "-fprint0", "-fprintf", "-fls"])
            case "curl": out += value(after: ["-o", "--output"])
            case "wget": out += value(after: ["-O", "--output-document"])
            case "dd": out += args.filter { $0.hasPrefix("of=") }.map { String($0.dropFirst(3)) }
            case "cp", "mv", "ln", "ditto", "install", "rsync":
                guard plain.count >= 2, !args.contains("-n"), !args.contains("--no-clobber"), let dest = plain.last else { break }
                out.append(dest)
                // Into a folder: each thing lands under its own name there.
                out += plain.dropLast().map { dest + "/" + ($0 as NSString).lastPathComponent }
            default: break
            }
        }
        return out
    }

    /// Files a command adds to the end of: ">>" and "tee -a".
    static func appendTargets(_ command: String) -> [String] {
        var out: [String] = []
        let bare = unquoted(command)
        if let re = try? NSRegularExpression(pattern: #"[0-9&]?>>\s*([^\s;|&<>]+)"#) {
            for m in re.matches(in: bare, range: NSRange(bare.startIndex..., in: bare)) {
                if let real = Range(m.range(at: 1), in: command) { out.append(String(command[real]).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))) }
            }
        }
        for words in split(command) where words.first.map({ ($0 as NSString).lastPathComponent }) == "tee" && words.contains(where: { $0 == "-a" || $0 == "--append" }) {
            out += words.dropFirst().filter { !$0.hasPrefix("-") }
        }
        return out
    }

    /// Commands inside this one: "$(…)", backticks, and the text given to "sh -c".
    static func innerCommands(_ command: String) -> [String] {
        var out: [String] = []
        let c = Array(command)
        var i = 0
        while i < c.count {
            if c[i] == "$", i + 1 < c.count, c[i + 1] == "(" {
                var depth = 1, j = i + 2
                while j < c.count, depth > 0 { if c[j] == "(" { depth += 1 } else if c[j] == ")" { depth -= 1 }; j += 1 }
                out.append(String(c[(i + 2)..<max(i + 2, j - 1)]))
                i = j
            } else if c[i] == "`" {
                var j = i + 1
                while j < c.count, c[j] != "`" { j += 1 }
                out.append(String(c[(i + 1)..<min(j, c.count)]))
                i = j + 1
            } else { i += 1 }
        }
        for words in split(command) {
            guard let first = words.first, shells.contains((first as NSString).lastPathComponent),
                  let k = words.firstIndex(of: "-c"), k + 1 < words.count else { continue }
            out.append(words[k + 1])
        }
        return out.filter { $0 != command }
    }

    /// A wildcard that could reach a hidden or Library folder, or a key file, is refused: it can't be checked word by word.
    static func wildcardReachesSecrets(_ word: String, base: String, home: String) -> String? {
        let path = PathRules.normalize(word.hasPrefix("/") ? word : base + "/" + word, home: home)
        let refused = "I don't use wildcards on hidden or Library folders, where keys are kept."
        let parts = path.split(separator: "/").map(String.init)
        if parts.contains(where: { $0.hasPrefix(".") && $0 != "." && $0 != ".." || ($0.first.map { "[{".contains($0) } == true && $0.contains(".")) || $0.contains("{.") || $0.contains(",.") }) { return refused }
        if path.hasPrefix(home + "/Library") || path == home + "/Library" { return refused }
        // "**" walks down through everything under where it starts.
        if let star = path.range(of: "**") {
            let from = String(path[..<star.lowerBound]).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if ("/" + from == home) || home.hasPrefix("/" + from + "/") || from.isEmpty { return refused }
        }
        // What it matches now, each checked like a named file.
        var g = glob_t()
        defer { globfree(&g) }
        if glob(path, GLOB_BRACE | GLOB_NOSORT, nil, &g) == 0 {
            for k in 0..<Int(g.gl_pathc) {
                guard let p = g.gl_pathv[k].map({ String(cString: $0) }) else { continue }
                // A folder matched by a wildcard isn't read by it; only files are.
                var dir: ObjCBool = false
                if FileManager.default.fileExists(atPath: p, isDirectory: &dir), dir.boolValue { continue }
                if case .block(let r) = PathRules.check(p, mode: .read, home: home).verdict { return r }
            }
        }
        return nil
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
    /// The command with redirect targets ("> file", "2>/dev/null", "< in") blanked, so a file name isn't taken for a program.
    static func withoutRedirects(_ command: String) -> String {
        var out = Array(command)
        let bare = Array(unquoted(command))
        guard bare.count == out.count else { return command }
        var i = 0
        while i < bare.count {
            let c = bare[i]
            guard c == ">" || c == "<", !(i + 1 < bare.count && bare[i + 1] == "(") else { i += 1; continue }
            if i > 0, bare[i - 1].isNumber || bare[i - 1] == "&" { out[i - 1] = " " }
            var j = i
            while j < bare.count, ">|&<".contains(bare[j]) || (j > i && bare[j].isNumber && bare[j - 1] == "&") { out[j] = " "; j += 1 }
            // "2>&1" points at another output, not a file: the word after it is the command's own.
            if j > i, bare[j - 1].isNumber { i = j; continue }
            while j < bare.count, bare[j] == " " || bare[j] == "\t" { j += 1 }
            while j < bare.count, !" \t;|&<>()\n".contains(bare[j]) { out[j] = " "; j += 1 }
            i = j
        }
        return String(out)
    }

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
