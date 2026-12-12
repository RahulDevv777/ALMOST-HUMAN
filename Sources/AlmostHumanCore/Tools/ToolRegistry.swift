import Foundation

/// The one list of tools. Every model and every voice mode is given the same declarations from here.
public struct ToolRegistry: Sendable {
    private let fixed: [ToolSpec]
    /// Tools that come and go (connected services), asked for afresh each time.
    private let more: @Sendable () -> [ToolSpec]
    private var specs: [ToolSpec] {
        let names = Set(fixed.map(\.name))
        return fixed + more().filter { !names.contains($0.name) }
    }

    public init(_ specs: [ToolSpec], more: @escaping @Sendable () -> [ToolSpec] = { [] }) {
        var seen = Set<String>()
        for s in specs { precondition(seen.insert(s.name).inserted, "duplicate tool name \(s.name)") }
        self.fixed = specs; self.more = more
    }

    public func spec(named name: String) -> ToolSpec? {
        specs.first { $0.name == name && $0.unavailableReason() == nil }
    }

    /// The tools that can run right now, in registry order.
    public var declarations: [ToolDeclaration] {
        specs.filter { $0.unavailableReason() == nil }.map(\.declaration)
    }

    public func unknownToolMessage(_ name: String) -> String {
        "There is no tool named \(name). Available tools: \(declarations.map(\.name).joined(separator: ", "))."
    }
}
