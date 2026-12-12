import Foundation

/// The `<state>` block the app puts at the top of every owner message: the current facts, not the owner's words.
public enum StateBlock {
    public static func render(now: Date, timeZone: TimeZone, frontApp: String?, actionsEnabled: Bool, extra: [String] = []) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "EEEE d MMMM yyyy, HH:mm"
        let offset = timeZone.secondsFromGMT(for: now)
        let sign = offset < 0 ? "-" : "+"
        let a = abs(offset)
        let utc = String(format: "UTC%@%02d:%02d", sign, a / 3600, (a % 3600) / 60)

        var lines = ["<state>", "time: \(f.string(from: now)) (\(timeZone.identifier), \(utc))"]
        if let frontApp { lines.append("front app: \(frontApp)") }
        lines.append("actions: \(actionsEnabled ? "on" : "off")")
        lines += extra
        lines.append("</state>")
        return lines.joined(separator: "\n")
    }
}
