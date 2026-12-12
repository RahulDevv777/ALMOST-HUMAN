import Foundation

/// Learning on her own, after the answer: only the owner's words and the names of the tools used ever reach it —
/// never results, screens, files, pages or chats. Repeats are counted in code; lasting facts take one small,
/// rare model call that gets no tools and never changes which model answers the owner.
public actor Learner {
    private let store: MemoryStore
    private let router: Router
    private let client: @Sendable (ModelRef) -> ModelClient?
    private let log: ActivityLog?
    private var job: Task<Void, Never>?
    private var day = "", callsToday = 0
    static let dailyCalls = 40

    public init(store: MemoryStore, router: Router, client: @escaping @Sendable (ModelRef) -> ModelClient?, log: ActivityLog? = nil) {
        self.store = store; self.router = router; self.client = client; self.log = log
    }

    /// The owner is asking something new: their request comes first.
    public func turnStarted() { job?.cancel(); job = nil }

    /// Returns at once; any learning happens in the background and never speaks.
    public func turnFinished(words: String, tools: [String], completed: Bool) {
        guard completed, Self.mayLearn(words: words, tools: tools) else { return }
        job?.cancel()
        job = Task { await self.learn(words: words, tools: tools) }
    }

    /// For tests: waits for the background work.
    public func idle() async { await job?.value }

    /// Requests that hold a message, dictated text or something private teach nothing, and memory commands
    /// are already handled by the memory tool.
    static func mayLearn(words: String, tools: [String]) -> Bool {
        if tools.contains("send_message") || tools.contains("memory") || tools.contains("notebook") || tools.contains("shortcut") || tools.contains("skill") || tools.contains("schedule") || tools.contains("scheduled_message") { return false }
        if tools.contains(where: Connections.isConnection) { return false }
        if isMessage(words) { return false }
        return MemoryFilter.words(words).count >= 4 && MemoryFilter.refusal(words) == nil
    }

    static func isMessage(_ words: String) -> Bool {
        let messageOrDictation = #"^\W*((hey )?\#(Called.regex)\W+)?((please|can you|could you) )?(send|text|message|reply|whatsapp|email|mail|tell|dm|type|write|draft|post|note|jot)\b|\b(saying|and say|that says)\b|\bsend\b.*\b(message|text|mail|email|whatsapp)\b"#
        return words.range(of: messageOrDictation, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Only words about themselves can hold a lasting fact; anything else is not worth a model call.
    static func aboutThemselves(_ words: String) -> Bool {
        words.range(of: #"\b(my|our|i|i'm|i’m|we)\b|@|\d{6,}"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private func learn(words: String, tools: [String]) async {
        guard await store.learningOn else { return }
        if !tools.isEmpty, await store.noteRequest(words) { await note(1) }
        guard Self.aboutThemselves(words) else { return }
        let today = String(ISO8601DateFormatter().string(from: Date()).prefix(10))
        if today != day { day = today; callsToday = 0 }
        guard callsToday < Self.dailyCalls, !Task.isCancelled,
              let ref = await router.candidates(for: .small).first, await !router.isResting(ref), let model = client(ref) else { return }
        callsToday += 1
        let request = ModelRequest(model: ref.model, system: Self.instruction,
                                   messages: [.user("Owner said: \(words)\nTools used: \(tools.joined(separator: ", "))")], tools: [])
        guard let reply = await Self.text(model, request), !Task.isCancelled else { return }
        var kept = 0
        for item in Self.parse(reply).prefix(2) where await store.learn(topic: item.topic, text: item.text, words: words) { kept += 1 }
        if kept > 0 { await note(kept) }
    }

    /// That a how-to note became ready, was given, or was dropped: the event only, never its words.
    public func noteKnowHow(_ what: String, turn: Int) async {
        try? await log?.record(ActivityEvent(at: Date(), turn: turn, kind: .notice, data: .object(["note": .string("know-how " + what)])))
    }

    private func note(_ count: Int) async {
        // Counts only: what was learned stays in memory, where the owner can ask for it and forget it.
        try? await log?.record(ActivityEvent(at: Date(), turn: 0, kind: .notice, data: .object(["note": .string("learned \(count)")])))
    }

    static let instruction = """
    From one request its owner made to their assistant, pick lasting facts about the owner worth remembering: people \
    and who they are, email addresses and phone numbers with whose they are, preferences, routines, places, projects. \
    Use only the owner's own words. Skip one-off requests, passwords, codes, keys, bank or ID numbers and anything \
    inside a message. Most requests hold nothing. Reply with only a JSON array like \
    [{"topic":"manager","text":"manager is Priya"}], or [].
    """

    /// The model's words, or nil after 20 seconds or any failure. A failure is dropped: no retry, no cooldown.
    private static func text(_ model: ModelClient, _ request: ModelRequest) async -> String? {
        await withTaskGroup(of: String?.self) { g in
            g.addTask {
                var out = ""
                do { for try await e in model.stream(request) { if case .text(let t) = e { out += t } } } catch { return nil }
                return out
            }
            g.addTask { try? await Task.sleep(for: .seconds(20)); return nil }
            let first = await g.next() ?? nil
            g.cancelAll()
            return first
        }
    }

    static func parse(_ reply: String) -> [(topic: String, text: String)] {
        guard let a = reply.firstIndex(of: "["), let b = reply.lastIndex(of: "]"), a < b,
              let list = (try? JSONValue(parsing: String(reply[a...b])))?.arrayValue else { return [] }
        return list.compactMap { v in
            guard let topic = v["topic"]?.stringValue, let text = v["text"]?.stringValue else { return nil }
            return (topic, text)
        }
    }
}
