import Foundation

/// Orders the models to try for a turn. A model that hit a rate limit or an outage rests until its
/// cooldown ends and moves to the back of the line meanwhile.
public actor Router {
    private var config: RoutingConfig
    private var coolingUntil: [ModelRef: Date] = [:]
    private let now: @Sendable () -> Date

    public init(config: RoutingConfig, now: @escaping @Sendable () -> Date = { Date() }) {
        self.config = config; self.now = now
    }

    public func update(_ config: RoutingConfig) { self.config = config }

    public func coolDown(_ ref: ModelRef, seconds: Double) {
        coolingUntil[ref] = now().addingTimeInterval(seconds)
    }

    /// Whether a model is sitting out after a rate limit or outage.
    public func isResting(_ ref: ModelRef) -> Bool { (coolingUntil[ref] ?? .distantPast) > now() }

    public func candidates(for slot: Slot) -> [ModelRef] {
        let order: [ModelRef?]
        switch slot {
        // Local mode: only the local brain, never online (owner, 2026-12-11). Otherwise the local brain is the last backup,
        // so a busy cloud service never leaves her silent.
        case .main: order = config.localMode && config.local != nil ? [config.local] : [config.main] + config.fallbacks + [config.local]
        case .small: order = config.localMode && config.local != nil ? [config.local] : [config.small, config.main] + config.fallbacks + [config.local]
        }
        var seen = Set<ModelRef>(), list: [ModelRef] = []
        for case let r? in order where seen.insert(r).inserted { list.append(r) }

        let t = now()
        let ready = list.filter { (coolingUntil[$0] ?? .distantPast) <= t }
        let resting = list.filter { (coolingUntil[$0] ?? .distantPast) > t }.sorted { coolingUntil[$0]! < coolingUntil[$1]! }
        return ready + resting
    }
}
