import Foundation

/// `level` counts the nudges of this focus, from 1: each one is said more sternly.
public enum FocusEvent: Equatable, Sendable { case nudge(level: Int), ended(drifts: Int) }

/// One stretch of focus: when to nudge and when it is over. The clock is passed in; nothing is stored.
public struct FocusSession: Sendable {
    static let stay: TimeInterval = 10, again: TimeInterval = 180, apart: TimeInterval = 60

    var list: [String]
    private let end: Date
    public private(set) var drifts = 0
    private var nudges = 0
    private var visit: (entry: String, since: Date, nudged: Bool)?
    private var lastSaid: Date?
    private var forgiven: FocusFront?

    public init(minutes: Int, list: [String], now: Date) {
        self.list = list
        end = now.addingTimeInterval(TimeInterval(minutes) * 60)
    }

    /// What is due now. It stays due until `said` is told it was spoken.
    public mutating func look(_ front: FocusFront?, now: Date) -> FocusEvent? {
        if now >= end { return .ended(drifts: drifts) }
        guard let front else { visit = nil; return nil }
        if let f = forgiven {
            if f.app == front.app && f.host == front.host { return nil }
            forgiven = nil
        }
        guard let entry = list.first(where: { Self.matches($0, front) }) else { visit = nil; return nil }
        if visit?.entry != entry { visit = (entry, now, false) }
        guard let v = visit, now.timeIntervalSince(v.since) >= Self.stay else { return nil }
        if let l = lastSaid, now.timeIntervalSince(l) < (v.nudged ? Self.again : Self.apart) { return nil }
        return .nudge(level: nudges + 1)
    }

    public mutating func said(_ event: FocusEvent, now: Date) {
        guard case .nudge = event else { return }
        nudges += 1
        if visit?.nudged == false { drifts += 1; visit?.nudged = true }
        lastSaid = now
    }

    /// Something other than the owner brought this to the front: quiet about it until it is left.
    public mutating func forgive(_ front: FocusFront?) { forgiven = front; visit = nil }

    /// A listed app, or in a browser a listed site: by its address, or by the window title when that can't be read.
    public static func matches(_ entry: String, _ front: FocusFront) -> Bool {
        func key(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }
        func spaced(_ s: String) -> String { " " + s.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " " }
        let wanted = key(entry)
        guard !wanted.isEmpty else { return false }
        if key(front.app) == wanted { return true }
        guard front.isBrowser else { return false }
        if let host = front.host?.lowercased() {
            let name = entry.lowercased()
            if name.contains(".") { return host == name || host.hasSuffix("." + name) }
            return host.split(separator: ".").dropLast().contains { key(String($0)) == wanted }
        }
        return front.title.map { spaced($0).contains(spaced(entry)) } ?? false
    }
}
