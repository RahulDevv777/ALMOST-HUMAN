import Foundation

/// Kinds of outward or destructive action. Each can have its "ask first" switched off separately.
public enum RiskCategory: String, Codable, Sendable, CaseIterable {
    case sendMessage, sendMail, post, pay, delete, overwrite, signOut, riskyCommand, riskyClick, scheduledSend, connection
}

/// What a particular call would do, decided from its arguments before it runs.
public enum RiskClass: Sendable, Equatable {
    case observe
    case act
    case outward(RiskCategory, summary: String)
    case blocked(String)

    public var isBlocked: Bool { if case .blocked = self { return true }; return false }
}

public struct ImageData: Codable, Sendable, Equatable {
    public let mimeType: String
    public let data: Data
    public init(mimeType: String, data: Data) { self.mimeType = mimeType; self.data = data }
}

public enum ToolStatus: String, Codable, Sendable { case ok, failed, unverified }

public struct ToolResult: Sendable, Equatable {
    public var status: ToolStatus
    public var text: String
    public var images: [ImageData]
    /// Set by a failure that must not be worked around: only these tools may run for the rest of the request.
    public var only: [String]?

    public init(status: ToolStatus, text: String, images: [ImageData] = []) {
        self.status = status; self.text = text; self.images = images
    }
    public static func ok(_ text: String) -> ToolResult { ToolResult(status: .ok, text: text) }
    public static func failed(_ text: String) -> ToolResult { ToolResult(status: .failed, text: text) }
    public static func unverified(_ text: String) -> ToolResult { ToolResult(status: .unverified, text: text) }
}

public struct ToolContext: Sendable {
    public let turn: Int
    public let callID: String
    public init(turn: Int, callID: String) { self.turn = turn; self.callID = callID }
}

/// What a model is told about a tool.
public struct ToolDeclaration: Sendable, Equatable {
    public let name: String
    public let description: String
    public let parameters: JSONSchema
    public init(name: String, description: String, parameters: JSONSchema) {
        self.name = name; self.description = description; self.parameters = parameters
    }
}

/// A tool, declared once: what the model sees, how risky a call is, and what it does.
public struct ToolSpec: Sendable {
    public let declaration: ToolDeclaration
    public var timeout: Duration
    public let classify: @Sendable (JSONValue) -> RiskClass
    public let run: @Sendable (JSONValue, ToolContext) async throws -> ToolResult
    public var unavailableReason: @Sendable () -> String?
    /// The question to put first if this call can send something and sends must ask just now (a shortcut); else nil.
    public var sends: @Sendable (JSONValue) -> String? = { _ in nil }
    /// Looked at before any yes/no question: a result here means the call would be refused, so nothing is asked.
    public var precheck: @Sendable (JSONValue, ToolContext) async -> ToolResult? = { _, _ in nil }

    public init(
        declaration: ToolDeclaration,
        timeout: Duration = .seconds(60),
        classify: @escaping @Sendable (JSONValue) -> RiskClass,
        run: @escaping @Sendable (JSONValue, ToolContext) async throws -> ToolResult,
        unavailableReason: @escaping @Sendable () -> String? = { nil }
    ) {
        self.declaration = declaration; self.timeout = timeout
        self.classify = classify; self.run = run; self.unavailableReason = unavailableReason
    }

    public var name: String { declaration.name }
}
