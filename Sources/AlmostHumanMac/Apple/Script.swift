import Foundation
import AlmostHumanCore

/// Runs AppleScript through `osascript`. The owner's words always travel as arguments (`on run argv`),
/// never inside the script's text, so nothing they say (or a page says) can become code.
public enum Script {
    public typealias Runner = @Sendable (_ source: String, _ args: [String]) async throws -> String

    public static let live: Runner = { source, args in try await run(source, args: args) }

    public static func run(_ source: String, args: [String], timeout: Duration = .seconds(30)) async throws -> String {
        let r = try await Spawn.run("/usr/bin/osascript", ["-"] + args, environment: ProcessInfo.processInfo.environment,
                                    input: Data(source.utf8), timeout: timeout, maxBytes: 400_000)
        if r.timedOut { throw HandsError("The app took too long (over \(Int(timeout.components.seconds)) s), so I stopped.") }
        guard r.status == 0 else { throw HandsError(friendly(String(decoding: r.errors, as: UTF8.self))) }
        return String(decoding: r.output, as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    /// osascript's error in words the owner can act on.
    static func friendly(_ err: String) -> String {
        if err.contains("-1743") || err.localizedCaseInsensitiveContains("not authorized") {
            return "Almost Human isn't allowed to control that app yet. Allow it in System Settings → Privacy & Security → Automation → Almost Human."
        }
        if err.contains("-600") { return "That app isn't running and couldn't be started." }
        let line = err.split(separator: "\n").first.map(String.init) ?? "The app didn't do it."
        return line.replacingOccurrences(of: #"^\d+:\d+: execution error: "#, with: "", options: .regularExpression)
    }
}
