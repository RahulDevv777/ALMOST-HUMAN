import Foundation

/// Where a watch that met a sign-in, an access request or a robot check stands with the owner.
public enum SignInStep: String, Sendable, CaseIterable {
    /// The page is open in front and she asked them to sign in.
    case asked
    /// No answer for a minute: she asked again.
    case reminded
    /// Still no answer: she rang them.
    case called
    /// They answered ("I'm doing it"): she waits for the page or for "done".
    case replied
    /// Nobody came: only this watch waits, with a note on the Dashboard.
    case paused
}

public enum SignInAction: Sendable, Equatable { case wait, remind, call }

/// Owner's rule (10 Dec): ask on the Mac; a minute with no answer → ask again; another minute → call; a missed call → pause.
public enum SignInLadder {
    public static let step: TimeInterval = 60

    public static func next(step: SignInStep, since: Date, now: Date) -> SignInAction {
        guard now.timeIntervalSince(since) >= Self.step else { return .wait }
        switch step {
        case .asked: return .remind
        case .reminded: return .call
        case .called, .replied, .paused: return .wait
        }
    }
}

extension Watch {
    /// The sign-in ladder, while it runs.
    public var signIn: (step: SignInStep, since: Date)? {
        let p = why.split(separator: ":")
        guard p.count == 3, p[0] == "signin", let s = SignInStep(rawValue: String(p[1])), let t = Double(p[2]) else { return nil }
        return (s, Date(timeIntervalSince1970: t))
    }
}

extension MemoryStore {
    /// Moves the ladder on. `asked` starts it only when it isn't already running (a page seen again doesn't restart it).
    /// False when nothing changed.
    @discardableResult
    public func signIn(_ id: Int64, step: SignInStep, at: Date) throws -> Bool {
        guard let w = try watches().first(where: { $0.id == id }) else { return false }
        if step == .asked, w.signIn != nil { return false }
        try db.run("UPDATE watches SET why = ?, paused = ? WHERE id = ?",
                   [.text("signin:\(step.rawValue):\(at.timeIntervalSince1970)"), .int(step == .paused ? 1 : 0), .int(id)])
        return true
    }

    /// They signed in (or said so): the ladder ends and the watch runs again. Nil id: the one waiting longest.
    public func signedIn(_ id: Int64?) throws -> Watch? {
        let waiting = try watches().filter { $0.signIn != nil }
        guard let w = id.map({ i in waiting.first { $0.id == i } }) ?? waiting.min(by: { $0.signIn!.since < $1.signIn!.since }) else { return nil }
        // "go": looked at once, without waiting for the Mac to be left alone.
        try db.run("UPDATE watches SET why = 'go', paused = 0, next = 0 WHERE id = ?", [.int(w.id)])
        return w
    }

    /// A report was given: counted, the "when" arming kept, and a one-time watch ends.
    public func reported(_ id: Int64, armed: Bool, ends: Bool, now: Date) throws {
        if ends { try db.run("DELETE FROM watches WHERE id = ?", [.int(id)]); return }
        try db.run("UPDATE watches SET reports = reports + 1, armed = ?, lastcall = ? WHERE id = ?",
                   [.int(armed ? 1 : 0), .double(now.timeIntervalSince1970), .int(id)])
    }

    /// Only the arming changes (a "when" watch seen false again may ring next time).
    public func arm(_ id: Int64, _ armed: Bool) throws {
        try db.run("UPDATE watches SET armed = ? WHERE id = ?", [.int(armed ? 1 : 0), .int(id)])
    }

    /// "Keep going?" was put on the Mac at this time (nil: no longer waiting).
    public func asked(_ id: Int64, at: Date?) throws {
        try db.run("UPDATE watches SET asking = ? WHERE id = ?", [.double(at?.timeIntervalSince1970 ?? 0), .int(id)])
        if let at { try askedNow(id, at: at) }
    }

    /// The owner's answer to "keep going?". Nil id: the watch asked most recently. Keep goes on; stop ends it.
    public func answer(_ id: Int64?, keep: Bool) throws -> Watch? {
        let all = try watches()
        let asked = all.filter { $0.asking != nil }
        let pick: Watch? = id.map { i in all.first { $0.id == i } } ?? asked.max(by: { $0.asking! < $1.asking! })
        guard let w = pick else { return nil }
        if keep { try db.run("UPDATE watches SET asking = 0 WHERE id = ?", [.int(w.id)]) }
        else { try db.run("DELETE FROM watches WHERE id = ?", [.int(w.id)]) }
        return w
    }

    public static let answerWindow: TimeInterval = 600

    /// Questions on the Mac left unanswered for ten minutes take the watch's default.
    public func expireAnswers(now: Date) throws -> [(watch: Watch, answer: WatchAnswer)] {
        try watches().filter { $0.asking.map { now.timeIntervalSince($0) >= Self.answerWindow } ?? false }.map { w in
            let a = WatchAsk.default(for: w.mode)
            _ = try answer(w.id, keep: a == .keep)
            return (w, a)
        }
    }

    /// A call's result. Missed calls in a row are counted, and the third pauses the watch (true then).
    public func callResult(_ id: Int64, pickedUp: Bool) throws -> Bool {
        if pickedUp { try db.run("UPDATE watches SET missed = 0 WHERE id = ?", [.int(id)]); return false }
        try db.run("UPDATE watches SET missed = missed + 1 WHERE id = ?", [.int(id)])
        guard let w = try watches().first(where: { $0.id == id }), WatchRoute.afterMissedCall(missed: w.missed) else { return false }
        try db.run("UPDATE watches SET paused = 1, why = 'missed' WHERE id = ?", [.int(id)])
        return true
    }
}

extension MemoryStore {
    /// The look right after a sign-in is done: back to normal.
    public func clearGo(_ id: Int64) throws { try db.run("UPDATE watches SET why = '' WHERE id = ? AND why = 'go'", [.int(id)]) }
}
