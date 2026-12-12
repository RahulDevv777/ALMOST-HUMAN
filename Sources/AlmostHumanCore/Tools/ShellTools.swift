import Foundation

/// `run_command`: a shell command in zsh, checked by `CommandRules` before it runs.
public enum ShellTools {
    static let maxOutput = 8_000

    public static func make(home: String) -> [ToolSpec] {
        let run = ToolSpec(
            declaration: ToolDeclaration(
                name: "run_command",
                description: "Run a shell command (zsh) on this Mac and get its output. Read-only commands (ls, df, du, grep, find, cat, ps, git status/log/diff…) run straight away; anything that changes things asks the owner first; administrator (sudo) and password commands are refused. Prefer the file tools for reading and writing files.",
                parameters: .object(["command": .string("The command line"), "folder": .string("Folder to run it in (default ~)")], required: ["command"])),
            timeout: .seconds(70),
            classify: { a in
                let folder = a["folder"]?.stringValue ?? "~"
                if case .block(let r) = PathRules.check(folder, mode: .read, home: home).verdict { return .blocked(r) }
                return CommandRules.classify(a["command"]?.stringValue ?? "", folder: folder, home: home)
            },
            run: { a, _ in
                let folder = PathRules.normalize(a["folder"]?.stringValue ?? "~", home: home)
                return await execute(a["command"]?.stringValue ?? "", folder: folder, timeout: .seconds(60))
            })
        return [run]
    }

    /// Runs `command` with keys and tokens removed from the environment. Output (stdout and stderr together)
    /// is capped; a command still running at `timeout`, or when the owner stops, is ended with its whole group.
    public static func execute(_ command: String, folder: String, timeout: Duration) async -> ToolResult {
        let r: Spawn.Result
        do {
            r = try await Spawn.run("/bin/zsh", ["-c", command], environment: cleanEnvironment(ProcessInfo.processInfo.environment),
                                    folder: folder, mergeErrors: true, timeout: timeout, maxBytes: maxOutput * 4)
        } catch { return .failed("I couldn't start the command: \(error.localizedDescription)") }
        var text = String(decoding: r.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count > maxOutput || r.cut { text = String(text.prefix(maxOutput)) + "\n…(output cut)" }
        if text.isEmpty { text = "(no output)" }
        if r.timedOut { return .failed("It ran too long (over \(Int(timeout.components.seconds)) s), so I stopped it.\n\(text)") }
        return r.status == 0 ? .ok(text) : .failed("Exit code \(r.status).\n\(text)")
    }

    static func cleanEnvironment(_ env: [String: String]) -> [String: String] {
        env.filter { k, _ in
            let u = k.uppercased()
            return !(u.hasPrefix("ALMOSTHUMAN_") || ["KEY", "TOKEN", "SECRET", "PASS", "AUTH", "CRED", "PAT", "SESSION", "COOKIE"].contains { u.contains($0) })
        }
    }

    public final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var on = false
        public init() {}
        /// True the first time only.
        public func set() -> Bool { lock.withLock { if on { return false }; on = true; return true } }
    }
}
