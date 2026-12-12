import Foundation

/// Focus mode as the owner sees it: the distraction list (kept in `focus.json` on this Mac), whether focus is on,
/// and what to say. Focus itself ends with the app.
public struct FocusMode: Sendable {
    private let file: URL
    public private(set) var list: [String]
    private var session: FocusSession?

    public init(file: URL) {
        self.file = file
        list = Self.load(file) ?? []
    }

    public var active: Bool { session != nil }

    public mutating func handle(_ request: FocusRequest, now: Date) -> String {
        switch request {
        case .start(let minutes):
            guard !list.isEmpty else { return "Your distraction list is empty. First say: add, then the name, to my distractions." }
            session = FocusSession(minutes: minutes, list: list, now: now)
            return "Focus is on for \(minutes) minutes. Tap Right Shift if you want me away."
        case .stop:
            guard let s = session else { return "Focus isn't on." }
            session = nil
            return "Focus is off, sir. \(Self.verdict(s.drifts))"
        case .add(let names):
            for n in names where !list.contains(where: { $0.lowercased() == n.lowercased() }) { list.append(n) }
            keep()
            return "Added \(names.joined(separator: " and ")) to your distractions."
        case .remove(let name):
            guard list.contains(where: { $0.lowercased() == name.lowercased() }) else { return "\(name) isn't on your list." }
            list.removeAll { $0.lowercased() == name.lowercased() }
            keep()
            return "Removed \(name) from your distractions."
        case .list:
            return list.isEmpty ? "Your distraction list is empty." : "Your distractions: \(list.joined(separator: ", "))."
        }
    }

    public mutating func look(_ front: FocusFront?, now: Date) -> FocusEvent? { session?.look(front, now: now) }

    public mutating func said(_ event: FocusEvent, now: Date) {
        if case .ended = event { session = nil } else { session?.said(event, now: now) }
    }

    public mutating func forgive(_ front: FocusFront?) { session?.forgive(front) }

    /// Said without being asked: short, so no second mic opens for it, and never with her name.
    public static func line(_ event: FocusEvent) -> String {
        switch event {
        case .nudge(let level): return nudges[min(max(level, 1), nudges.count) - 1]
        case .ended(let drifts): return "Time's up, sir. \(verdict(drifts))"
        }
    }

    /// The owner's choice: commanding, and much sterner each time.
    private static let nudges = [
        "Stop right there, sir. Back to work. Now.",
        "Again, sir? Close it. That is an order.",
        "Enough, sir! Your goal is waiting. Move!",
        "Unacceptable, sir! Shut it down. This instant!",
        "That is it, sir. No excuses. Close. It. Now!",
    ]

    private static func verdict(_ slips: Int) -> String {
        switch slips {
        case 0: return "Not one slip. Outstanding."
        case 1: return "One slip. Do better."
        case 2: return "2 slips. Do better."
        default: return "\(slips) slips. That is unacceptable."
        }
    }

    private static func load(_ file: URL) -> [String]? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String].self, from: $0) }
    }

    /// Saves the list. A file that couldn't be read is set aside first, never written over.
    private mutating func keep() {
        session?.list = list
        let files = FileManager.default
        if files.fileExists(atPath: file.path), Self.load(file) == nil {
            try? files.moveItem(at: file, to: file.appendingPathExtension("broken"))
        }
        try? JSONEncoder().encode(list).write(to: file, options: .atomic)
    }
}
