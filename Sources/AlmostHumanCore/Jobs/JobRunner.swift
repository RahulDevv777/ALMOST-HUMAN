import Foundation

/// Runs one job with nobody there: a short list of reading tools and adding a note, no yes/no (anything that
/// would ask is refused), no conversation before it, and nothing learned from it. All held here, not in the prompt.
public enum JobRunner {
    /// Tool → the actions allowed; nil means the tool itself only reads.
    static let allowed: [String: Set<String>?] = ["web_search": nil, "read_page": nil, "briefing": nil,
        "calendar": ["list"], "reminders": ["list"], "notebook": ["add", "search", "read", "list", "pending"]]
    static let web: Set<String> = ["web_search", "read_page"]

    /// A timer only has to ring: no model, no tools, so nothing can block it.
    public static func timerLine(_ what: String) -> String? {
        what.range(of: #"\btimer\b"#, options: [.regularExpression, .caseInsensitive]) == nil ? nil : "Your timer's up."
    }
    static let maxSpoken = 600

    public struct Report: Sendable {
        public let spoken: String
        public let completed: Bool
        /// Something it tried was refused.
        public let blocked: Bool
    }

    private struct NoOne: Confirmer { func confirm(_ question: String) async -> Bool { false } }

    /// The tools a job gets. Once it has read private things, the web is closed to it, so nothing it read
    /// can be carried out in an address or a search.
    static func restrict(_ tools: [ToolSpec], seen: Flag) -> [ToolSpec] {
        tools.compactMap { tool in
            guard let actions = allowed[tool.name] else { return nil }
            let name = tool.name
            var limited = ToolSpec(
                declaration: tool.declaration, timeout: tool.timeout,
                classify: { a in
                    if let actions, !actions.contains(a["action"]?.stringValue ?? "") { return .blocked("A job can't do that with nobody there.") }
                    if tool.sends(a) != nil { return .blocked("A job never sends anything.") }
                    switch tool.classify(a) {
                    case .outward: return .blocked("That needs the owner's yes, and they are not here.")
                    case let other: return other
                    }
                },
                run: { a, context in
                    if web.contains(name), seen.isSet { return .failed("No more web in this job: it has read private things.") }
                    if !web.contains(name) { seen.set() }
                    return try await tool.run(a, context)
                })
            limited.unavailableReason = tool.unavailableReason
            return limited
        }
    }

    static func limits(budget: Duration?) -> LoopLimits {
        var limits = LoopLimits()
        limits.hedgeAfter = nil   // nobody is waiting: never spend a second request on it
        if let budget { limits.turnBudget = budget }
        return limits
    }

    public static func run(_ what: String, router: Router, client: @escaping @Sendable (ModelRef) -> ModelClient?, tools: [ToolSpec],
                           settings: SafetySettings, system: String, facts: [String] = [], log: ActivityLog?, now: Date = Date(), timeZone: TimeZone = .current,
                           budget: Duration? = nil) async -> Report {
        // Nobody is waiting on a background job: a slow free model may take its time.
        let limits = Self.limits(budget: budget)
        let loop = AgentLoop(router: router, client: client, registry: ToolRegistry(restrict(tools, seen: Flag())),
                             gate: { SafetyGate(settings: settings) }, confirmer: NoOne(), log: log, limits: limits)
        let state = StateBlock.render(now: now, timeZone: timeZone, frontApp: nil, actionsEnabled: settings.actionsEnabled, extra: facts)
        let ask = "\(state)\nA scheduled job of the owner's. They are not here and can't answer. Look things up as needed (anything from the web first), then say the result in a few short spoken sentences. If it needs something you can't do now, say so.\nThe job: \(what)"
        let out = await loop.run(system: system, history: [], user: .user(ask), slot: .background, turn: 0, onEvent: { _ in })
        let blocked = out.messages.contains { $0.role == .tool && $0.isError && ($0.text.hasPrefix("Blocked:") || $0.text.contains("No such tool") || $0.text.hasPrefix("No more web")) }
        return Report(spoken: spoken(out.finalText), completed: out.status == .completed, blocked: blocked)
    }

    /// What may be said aloud: never her own wake words (she must not call herself), and not at great length.
    public static func spoken(_ text: String) -> String {
        let t = text.replacingOccurrences(of: #"(?i)\b(hey[ ,]*)?\#(Called.regex)\b[,]?"#, with: "", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return t.count > maxSpoken ? String(t.prefix(maxSpoken)) + "… and more." : t
    }
}
