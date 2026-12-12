import Foundation

public struct SafetySettings: Codable, Sendable, Equatable {
    /// "Let Almost Human act": clicking, typing, opening and writing new files without asking.
    public var actionsEnabled = true
    /// Categories whose "ask first" the owner turned off, until the given time.
    public var askOff: [RiskCategory: Date] = [:]
    public init() {}
}

/// Decides, in code, whether a call runs, asks the owner first, or is refused. Text the call read
/// from screens, pages or files never reaches this decision.
public struct SafetyGate: Sendable {
    public let settings: SafetySettings
    public let now: Date

    public init(settings: SafetySettings, now: Date = Date()) {
        self.settings = settings; self.now = now
    }

    public func verdict(for risk: RiskClass) -> Verdict {
        switch risk {
        case .observe: return .allow
        case .act: return settings.actionsEnabled ? .allow : .block("Actions are off. Turn on \"Let Almost Human act\" in Settings.")
        case .outward(let category, let summary):
            // A message that will go out with nobody watching, or anything done through a connected service, is
            // always approved, whatever is switched off.
            if category != .scheduledSend, category != .connection, let until = settings.askOff[category], until > now { return .allow }
            return .ask(summary)
        case .blocked(let reason): return .block(reason)
        }
    }
}
