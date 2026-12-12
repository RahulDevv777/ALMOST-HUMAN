import Foundation

/// What a watch's check leads to, decided in code: whether to report, where, and whether to ask "keep going?".
public enum WatchRoute {
    /// once: report and end. every: report each time. when: report when it is true and armed, then wait for it to
    /// be false again before it may ring again. new: report only what is new or changed.
    public static func report(mode: WatchMode, armed: Bool, verdictYes: Bool, isNew: Bool) -> (report: Bool, armed: Bool, ends: Bool) {
        switch mode {
        case .once: return (true, armed, true)
        case .every: return (true, armed, false)
        case .when: return (verdictYes && armed, !verdictYes, false)
        case .new: return (isNew, armed, false)
        }
    }

    /// The first report says where things stand; from the second on (every report of a "when"), she asks. Never for once.
    /// Not more than once in ten minutes for the same watch: a fast watch (every 30 seconds) mustn't nag.
    public static let askGap: TimeInterval = 600
    public static func asks(mode: WatchMode, reportNumber: Int, lastAsked: Date?, now: Date) -> Bool {
        guard asks(mode: mode, reportNumber: reportNumber) else { return false }
        return lastAsked.map { now.timeIntervalSince($0) >= askGap } ?? true
    }

    public static func asks(mode: WatchMode, reportNumber: Int) -> Bool {
        switch mode {
        case .once: return false
        case .when: return true
        case .every, .new: return reportNumber >= 2
        }
    }

    /// Only the channels the owner asked for. A first look with nothing to report yet doesn't ring them.
    public static func channels(_ tell: WatchTell, firstLook: Bool, mode: WatchMode) -> WatchTell {
        if firstLook, tell == .call, mode == .when || mode == .new { return [] }
        return tell
    }

    /// Calls missed in a row that pause the watch.
    public static let missedLimit = 3
    public static func afterMissedCall(missed: Int) -> Bool { missed >= missedLimit }
    /// Only a call that rang and wasn't picked up counts; one never placed (the hourly limit, the line down) doesn't.
    public static func countsAsMissed(_ o: CallOutcome) -> Bool { o == .missed }
}
