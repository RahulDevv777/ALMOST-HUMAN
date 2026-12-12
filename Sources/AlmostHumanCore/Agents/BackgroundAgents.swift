import Foundation

/// The background agents: one works at a time, the others wait their turn.
public actor BackgroundAgents {
    public struct Question: Sendable, Equatable {
        /// Its own number, so a click answers only the question it was shown for.
        public let id: Int
        public let text: String
    }

    public struct Item: Sendable, Equatable, Identifiable {
        public var run: AgentRun
        /// What it is doing just now.
        public var step: String
        /// Waiting for the owner's yes or no.
        public var question: Question?
        public var id: Int64 { run.id }
    }

    /// The newest cards, always including one that is asking.
    public static func corner(_ items: [Item], atMost: Int) -> [Item] {
        var shown = Array(items.suffix(atMost))
        if let asking = items.first(where: { $0.question != nil }), !shown.contains(where: { $0.id == asking.id }), !shown.isEmpty {
            shown[0] = asking
        }
        return shown
    }

    public struct World: Sendable {
        public var work: @Sendable (AgentRun, _ step: @escaping @Sendable (String) -> Void) async -> AgentWorker.Report
        /// False while one should not start: the owner is talking to Almost Human, or the model is resting.
        public var ready: @Sendable () async -> Bool
        public var poll: Duration
        public var changed: @Sendable ([Item]) async -> Void
        public var finished: @Sendable (AgentRun) async -> Void
        /// For the log: what happened and the agent's number. Never its words.
        public var note: @Sendable (String, Int64) async -> Void
        /// The owner has been given this one's result.
        public var read: @Sendable (Int64) async -> Void
        /// How long a question waits for the owner before it counts as a no.
        public var patience: Duration

        public init(work: @escaping @Sendable (AgentRun, _ step: @escaping @Sendable (String) -> Void) async -> AgentWorker.Report,
                    ready: @escaping @Sendable () async -> Bool, poll: Duration = .seconds(5),
                    changed: @escaping @Sendable ([Item]) async -> Void, finished: @escaping @Sendable (AgentRun) async -> Void,
                    note: @escaping @Sendable (String, Int64) async -> Void,
                    read: @escaping @Sendable (Int64) async -> Void = { _ in }, patience: Duration = .seconds(600)) {
            self.work = work; self.ready = ready; self.poll = poll; self.changed = changed; self.finished = finished; self.note = note; self.read = read; self.patience = patience
        }
    }

    private let store: MemoryStore
    private let home: String
    private let world: World
    /// Oldest first: those of this run of Almost Human, until the owner closes them.
    private var shown: [Item] = []
    private var current: (id: Int64, task: Task<Void, Never>)?
    private struct Pending {
        let question: Int
        let agent: Int64
        let reply: CheckedContinuation<Bool, Never>
        let timer: Task<Void, Never>
        let logged: Task<Void, Never>
    }
    private var pending: Pending?
    private var asked = 0

    public init(store: MemoryStore, home: String, world: World) {
        self.store = store; self.home = home; self.world = world
    }

    public func items() -> [Item] { shown }

    /// Agents the owner asked to be phoned about when they end, with the line to open that call with.
    private var callOnEnd: [Int64: String] = [:]

    /// "Call me when it's done": remembers the call for agent `id`, or for the newest one still going.
    /// The number it is kept for, or nil when none is waiting or working.
    public func callWhenDone(_ id: Int64?, opening: String) -> Int64? {
        guard let item = id.map({ n in shown.first { $0.id == n && $0.run.active } }) ?? shown.last(where: { $0.run.active }) else { return nil }
        callOnEnd[item.id] = opening
        return item.id
    }

    /// The opening line of the call asked for when this agent ends, once; nil if none was asked for.
    public func takeCall(_ id: Int64) -> String? { callOnEnd.removeValue(forKey: id) }

    public func recent() async -> [AgentRun] { await store.agents() }

    public func start(kind: String, task: String, folder: String? = nil, turn: Int, now: Date = Date(), calendar: Calendar = .current) async throws -> AgentRun {
        let run = try await store.addAgent(kind: kind, task: task, folder: folder, turn: turn, home: home, now: now, calendar: calendar)
        shown.append(Item(run: run, step: ""))
        await world.note("queued", run.id)
        await publish()
        pump()
        return run
    }

    /// Starts the follow-up of a watch that fired.
    public func startForWatch(followUp: String, finding: String, now: Date = Date(), calendar: Calendar = .current) async throws -> AgentRun {
        let run = try await store.addWatchAgent(followUp: followUp, finding: finding, home: home, now: now, calendar: calendar)
        shown.append(Item(run: run, step: ""))
        await world.note("queued", run.id)
        await publish()
        pump()
        return run
    }

    /// The working agent's yes-or-no question. It waits on its card; anything but the owner's yes is a no.
    public func ask(_ agent: Int64, _ text: String) async -> Bool {
        guard !Task.isCancelled, pending == nil, live(agent)?.run.state == .working else { return false }
        asked += 1
        let number = asked
        return await withTaskCancellationHandler {
            await withCheckedContinuation { reply in
                guard !Task.isCancelled, let i = shown.firstIndex(where: { $0.id == agent }) else { return reply.resume(returning: false) }
                shown[i].question = Question(id: number, text: text)
                let patience = world.patience
                pending = Pending(question: number, agent: agent, reply: reply,
                                  timer: Task {
                                      try? await Task.sleep(for: patience)
                                      if !Task.isCancelled { await self.settle(number, yes: false, note: "no answer") }
                                  },
                                  logged: Task { await self.world.note("asked", agent) })
                Task { await self.publish() }
            }
        } onCancel: {
            Task { await self.settle(number, yes: false, note: nil) }
        }
    }

    /// The owner's click, and only that: no tool reaches this.
    public func answer(_ agent: Int64, question: Int, yes: Bool) async {
        guard pending?.agent == agent else { return }
        await settle(question, yes: yes, note: yes ? "said yes" : "said no")
    }

    private func settle(_ question: Int, yes: Bool, note: String?) async {
        guard let p = pending, p.question == question else { return }
        pending = nil
        p.timer.cancel()
        if let i = shown.firstIndex(where: { $0.id == p.agent }) { shown[i].question = nil }
        await p.logged.value
        if let note { await world.note(note, p.agent) }
        await publish()
        p.reply.resume(returning: yes)
    }

    /// Stops one, or all of them (nil). Returns those it stopped.
    @discardableResult
    public func stop(_ id: Int64?) async -> [AgentRun] {
        var stopped: [AgentRun] = []
        for i in shown.indices where shown[i].run.active && (id == nil || shown[i].id == id) {
            shown[i].run.state = .stopped
            shown[i].run.line = "You stopped it."
            shown[i].step = ""
            stopped.append(shown[i].run)
        }
        if let pending, stopped.contains(where: { $0.id == pending.agent }) { await settle(pending.question, yes: false, note: nil) }
        if let current, stopped.contains(where: { $0.id == current.id }) { current.task.cancel() }
        for run in stopped {
            await store.setAgent(run.id, .stopped, run.line)
            await world.note("stopped", run.id)
        }
        await publish()
        return stopped
    }

    /// Takes a finished one off the corner. Its folder and record stay.
    public func dismiss(_ id: Int64) async {
        shown.removeAll { $0.id == id && !$0.run.active }
        await publish()
    }

    public func resultGiven(_ id: Int64) async { await world.read(id) }

    private func publish() async { await world.changed(shown) }

    private func pump() {
        guard current == nil, let next = shown.first(where: { $0.run.state == .waiting }) else { return }
        current = (next.id, Task { await self.go(next.id) })
    }

    private func live(_ id: Int64) -> Item? { shown.first { $0.id == id && $0.run.active } }

    private func set(_ id: Int64, _ change: (inout Item) -> Void) async {
        guard let i = shown.firstIndex(where: { $0.id == id && $0.run.active }) else { return }
        change(&shown[i])
        await publish()
    }

    private func go(_ id: Int64) async {
        while !Task.isCancelled, live(id) != nil, !(await world.ready()) { try? await Task.sleep(for: world.poll) }
        if !Task.isCancelled, let item = live(id) {
            await set(id) { $0.run.state = .working }
            await store.setAgent(id, .working, "")
            await world.note("started", id)
            let report = await world.work(item.run) { step in Task { await self.set(id) { $0.step = step } } }
            // One the owner stopped stays stopped, whatever came back.
            if live(id) != nil {
                let state: AgentRun.State = report.done ? .done : .failed
                var ended = item.run
                ended.state = state; ended.line = report.line
                await set(id) { $0.run = ended; $0.step = "" }
                await store.setAgent(id, state, report.line)
                await world.note(state == .done ? "finished" : "failed", id)
                await world.finished(ended)
            }
        }
        current = nil
        pump()
    }
}
