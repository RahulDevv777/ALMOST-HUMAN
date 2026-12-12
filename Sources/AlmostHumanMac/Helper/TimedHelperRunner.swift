import Foundation
import AlmostHumanCore

/// Runs a waiting take over at its time: warn, wait for the hands to be still, check again, take it, start.
/// Ten minutes past its time without a free moment, it is dropped and said so. Never late, never twice.
@MainActor
public final class TimedHelperRunner {
    public struct World {
        var now: () -> Date
        /// Why the screen can't be taken just now, or nil.
        var busy: () -> String?
        /// She is put away and nothing else is running.
        var free: () -> Bool
        /// Says it if she is quiet; false if she couldn't.
        var warn: (String) async -> Bool
        var pause: () async -> Void
        var installed: () -> [String]
        var actionsOn: () -> Bool
        var start: (HelperPlan) -> Void
        var tell: (String) -> Void
        var note: (String) async -> Void
        public init(now: @escaping () -> Date, busy: @escaping () -> String?, free: @escaping () -> Bool, warn: @escaping (String) async -> Bool,
                    pause: @escaping () async -> Void, installed: @escaping () -> [String], actionsOn: @escaping () -> Bool,
                    start: @escaping (HelperPlan) -> Void, tell: @escaping (String) -> Void, note: @escaping (String) async -> Void) {
            self.now = now; self.busy = busy; self.free = free; self.warn = warn; self.pause = pause; self.installed = installed
            self.actionsOn = actionsOn; self.start = start; self.tell = tell; self.note = note
        }
    }

    public static let heads = "Your take over is due. I'm about to take your mouse and keyboard, so hands off, please. Tap Right Shift to skip it."
    private let store: MemoryStore
    private let calendar: Calendar
    private let world: World
    private var warned: [Int64: Date] = [:]
    /// The one being warned about right now.
    private var warning: Int64?
    private var skipped = false
    private var working = false

    public init(store: MemoryStore, calendar: Calendar = .current, world: World) {
        self.store = store; self.calendar = calendar; self.world = world
    }

    /// Right Shift or "Hey Almost Human" during the warning: this run is dropped. False when no warning is on.
    public func skip() -> Bool {
        guard warning != nil, !skipped else { return false }
        skipped = true
        return true
    }

    /// Looked at every few seconds; at most one thing happens.
    public func tick() async {
        guard !working else { return }
        working = true
        defer { working = false; warning = nil; skipped = false }
        guard let h = (try? await store.timedHelpers())?.first(where: { $0.next <= world.now() }) else { return }
        if world.now().timeIntervalSince(h.next) > MemoryStore.helperLateLimit {
            return await drop(h, "I didn't do your take over: I couldn't get a free moment within ten minutes of its time.", "skipped, too late")
        }
        guard world.free(), world.busy() == nil else { return }
        if let why = refusal(h) { return await drop(h, "I didn't do your take over: \(why).", "skipped, not allowed") }
        guard let line = ScheduledSend.warning(lastSaid: warned[h.id], now: world.now()) else { return }
        warning = h.id
        await world.note("due")
        guard await world.warn(line == ScheduledSend.heads ? Self.heads : "Starting your take over now.") else { return }
        warned[h.id] = world.now()
        if !skipped { await world.pause() }
        if skipped { return await drop(h, "Okay, I won't do that take over.", "skipped by the owner") }
        guard world.free(), world.busy() == nil, world.now().timeIntervalSince(h.next) <= MemoryStore.helperLateLimit else { return }
        guard (try? await store.passHelper(id: h.id, now: world.now(), calendar: calendar)) != nil else { return }
        warned[h.id] = nil
        guard (try? await store.countHelperRun(now: world.now(), calendar: calendar)) == true else {
            await world.note("skipped, daily limit")
            return world.tell("I didn't do your take over: ten have run today.")
        }
        await world.note("start")
        world.start(HelperPlan(task: h.task, apps: h.apps, words: h.words))
    }

    private func refusal(_ h: TimedHelper) -> String? {
        if !world.actionsOn() { return "actions are off in Settings" }
        let here = Set(world.installed())
        if let gone = h.apps.first(where: { !here.contains($0) }) { return "\(gone) isn't on this Mac" }
        if let never = h.apps.first(where: HandRules.isNever) { return "I won't take over \(never)" }
        return nil
    }

    private func drop(_ h: TimedHelper, _ say: String, _ note: String) async {
        guard (try? await store.passHelper(id: h.id, now: world.now(), calendar: calendar)) != nil else { return }
        warned[h.id] = nil
        await world.note(note)
        world.tell(say)
    }
}
