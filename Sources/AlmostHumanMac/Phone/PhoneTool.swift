import Foundation
import AlmostHumanCore

/// Calls to place later, kept in memory only: a call set for in 2 minutes is lost if Almost Human quits first.
public actor CallScheduler {
    public static let maxPending = 5, maxMinutes = 1440
    private var tasks: [Int: Task<Void, Never>] = [:]
    private var next = 0
    private let place: @Sendable (String) async -> Bool
    private let sleep: @Sendable (Duration) async -> Void

    public init(place: @escaping @Sendable (String) async -> Bool, sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.place = place; self.sleep = sleep
    }

    public var count: Int { tasks.count }

    /// False when `minutes` is out of range or 5 calls are already waiting.
    public func schedule(_ opening: String, minutes: Int) -> Bool {
        guard (1...Self.maxMinutes).contains(minutes), tasks.count < Self.maxPending else { return false }
        next += 1
        let id = next, place = place, sleep = sleep
        tasks[id] = Task { [weak self] in
            await sleep(.seconds(minutes * 60))
            // A busy line gets a few more tries; then it is given up on.
            for attempt in 0..<6 where !Task.isCancelled {
                if await place(opening) { break }
                if attempt < 5 { await sleep(.seconds(20)) }
            }
            await self?.done(id)
        }
        return true
    }

    func done(_ id: Int) { tasks[id] = nil }

    public func cancelAll() { tasks.values.forEach { $0.cancel() }; tasks = [:] }
}

/// "Almost Human calls you": the one tool that rings the owner's own phone, now or in a few minutes.
public enum PhoneTool {
    /// True when the owner's words ask to be phoned after something ("call me once you get the report").
    /// Their own words decide this, so a call comes even if the model forgets to ask for one.
    public static func asksForCallAfter(_ words: String) -> Bool {
        let t = words.lowercased()
        let call = t.range(of: #"\b(call|ring|phone)\s+(me|back)\b|give me a (call|ring)"#, options: .regularExpression) != nil
        let later = t.range(of: #"\b(when|once|after|as soon as|then)\b"#, options: .regularExpression) != nil
        return call && later
    }

    /// "Keep an eye on … and call me when …": a watch, which makes its own call, not a call after an agent.
    public static func isWatchRequest(_ words: String) -> Bool {
        words.range(of: #"\b(keep (an |a close )?eye on|watch|monitor|keep (checking|track of|tabs on)|look out for)\b"#,
                    options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// A call opens short: at most about 240 characters, cut after a whole sentence when there is one.
    public static func shortOpening(_ text: String, limit: Int = 240) -> String {
        let t = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count > limit else { return t }
        let cut = t.prefix(limit)
        if let i = cut.lastIndex(where: { ".!?".contains($0) }), cut.distance(from: cut.startIndex, to: i) > limit / 3 { return String(cut[...i]) }
        return String(cut).trimmingCharacters(in: .whitespaces) + "."
    }

    /// Stands in for `call_me` until the phone line is set up.
    public static func notSetUp() -> ToolSpec {
        let why = "Phone calls aren't set up yet. You can set them up in Settings, under Phone."
        return ToolSpec(
            declaration: ToolDeclaration(
                name: "call_me",
                description: "Calling the owner's phone is NOT set up. Asked to call them or their phone: don't open apps or try any other way; tell them: \(why)",
                parameters: .object([:])),
            classify: { _ in .observe },
            run: { _, _ in
                var r = ToolResult.failed(why); r.only = []   // nothing else is tried
                return r
            })
    }

    /// `place` asks for a call that opens with the given line; false when it can't be placed now.
    /// `later` keeps a call for some minutes from now; false when it can't be kept.
    /// `afterAgent` keeps a call for when a background agent ends (its number, or the newest one going); the number it was kept for, or nil.
    public static func make(place: @escaping @Sendable (String) async -> Bool,
                            later: (@Sendable (String, Int) async -> Bool)? = nil,
                            afterAgent: (@Sendable (String, Int64?) async -> Int64?)? = nil) -> ToolSpec {
        ToolSpec(
            declaration: ToolDeclaration(
                name: "call_me",
                description: """
                    Ring the owner's own phone and talk to them there. Use it only when the owner asks you to call them: now, \
                    or later ("call me back in 2 minutes", "call me and remind me to ..."). For a later call give minutes. \
                    When they ask to be called after a background agent or its research is done ("call me when the report is ready"), \
                    set after_agent true right after you start it: the call then comes when it ends, with what it found, and you say nothing more. \
                    When they ask to be called after you finish something now, finish it first, then call with the result in the opening line. \
                    "Keep an eye on X and call me when it comes" is a watch: the watch calls them when it happens, so don't call now to confirm it. \
                    Anything that can change (a price, news, a page, a score) to be told later ("after one minute call me with the silver price") is \
                    also a watch (mode once, tell call): it is looked up at that time, so don't look it up now and don't use call_me for it. \
                    It never calls anyone else. Give a short opening line (one or two short sentences) to say when they answer, \
                    and if they asked to be reminded of something, put the reminder in that line.
                    """,
                parameters: .object(["opening": .string("what to say first when they pick up, one or two short sentences"),
                                     "minutes": .integer("ring this many minutes from now (1 to 1440); leave out to ring now"),
                                     "after_agent": .boolean("ring when a background agent has finished, instead of now"),
                                     "agent": .integer("with after_agent: that agent's number; leave out for the newest one still going")], required: ["opening"])),
            classify: { _ in .act },
            run: { a, _ in
                let line = shortOpening(a["opening"]?.stringValue ?? "")
                guard !line.isEmpty else { return .failed("Say what to open the call with.") }
                if a["after_agent"]?.boolValue == true {
                    guard let afterAgent, let id = await afterAgent(line, a["agent"]?.intValue.map { Int64($0) }) else {
                        return .failed("No background agent is waiting or working to call about. Tell the owner in words.")
                    }
                    return .ok("I'll ring the owner when background agent \(id) ends, with what it found. Tell them in one short line, and stop. Don't say the result yourself.")
                }
                if let minutes = a["minutes"]?.intValue {
                    guard let later, await later(line, minutes) else {
                        return .failed("I couldn't set that call: it must be 1 to 1440 minutes from now, with at most 5 waiting. Tell the owner in words.")
                    }
                    return .ok("The call is set for \(minutes) minute\(minutes == 1 ? "" : "s") from now, and is lost if Almost Human is closed before then. Tell the owner in one short line, and stop.")
                }
                guard await place(line) else {
                    return .failed("I can't ring right now: the phone line is off, not ready, busy, or I've called a lot this hour. Tell the owner in words instead.")
                }
                return .ok("The call is being placed to the owner's phone. Tell them in one short line that you're ringing them, and stop.")
            })
    }
}
