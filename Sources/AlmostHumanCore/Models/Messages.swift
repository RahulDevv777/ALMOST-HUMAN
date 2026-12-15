import Foundation

public enum Role: String, Codable, Sendable { case user, assistant, tool }

public enum ContentPart: Codable, Sendable, Equatable {
    case text(String)
    case image(ImageData)
}

/// A model's request to run a tool. `meta` carries provider data that must be sent back unchanged
/// (Gemini's `thoughtSignature`) and flags such as `invalidArguments`.
public struct ToolCall: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var arguments: JSONValue
    public var meta: [String: JSONValue]

    public init(id: String, name: String, arguments: JSONValue, meta: [String: JSONValue] = [:]) {
        self.id = id; self.name = name; self.arguments = arguments; self.meta = meta
    }
}

/// One message in a conversation, in a provider-neutral shape.
public struct ChatMessage: Codable, Sendable, Equatable {
    public var role: Role
    public var parts: [ContentPart]
    public var toolCalls: [ToolCall]
    public var toolCallID: String?
    public var toolName: String?
    public var isError: Bool

    public init(role: Role, parts: [ContentPart], toolCalls: [ToolCall] = [], toolCallID: String? = nil, toolName: String? = nil, isError: Bool = false) {
        self.role = role; self.parts = parts; self.toolCalls = toolCalls
        self.toolCallID = toolCallID; self.toolName = toolName; self.isError = isError
    }

    public static func user(_ text: String, images: [ImageData] = []) -> ChatMessage {
        ChatMessage(role: .user, parts: [.text(text)] + images.map(ContentPart.image))
    }

    public static func assistant(_ text: String, calls: [ToolCall] = []) -> ChatMessage {
        ChatMessage(role: .assistant, parts: text.isEmpty ? [] : [.text(text)], toolCalls: calls)
    }

    public static func toolResult(callID: String, name: String, result: ToolResult) -> ChatMessage {
        let text = result.status == .unverified ? "[unverified] \(result.text)" : result.text
        return ChatMessage(role: .tool, parts: [.text(text)] + result.images.map(ContentPart.image),
                           toolCallID: callID, toolName: name, isError: result.status != .ok)
    }

    /// All text parts joined.
    public var text: String {
        parts.compactMap { if case .text(let t) = $0 { return t }; return nil }.joined()
    }

    public var images: [ImageData] {
        parts.compactMap { if case .image(let i) = $0 { return i }; return nil }
    }
}

public struct ModelRequest: Sendable {
    public var model: String
    public var system: String
    public var messages: [ChatMessage]
    public var tools: [ToolDeclaration]
    public var maxOutputTokens: Int?
    /// How hard a thinking model should think before it answers ("low", "high"). nil leaves the provider's default,
    /// which for today's NVIDIA models is their most effort: most of Almost Human's slow steps were the model
    /// writing hidden thinking, not waiting (2026-12-15: 481 s of 726 s).
    public var reasoning: String?

    public init(model: String, system: String, messages: [ChatMessage], tools: [ToolDeclaration], maxOutputTokens: Int? = nil,
                reasoning: String? = nil) {
        self.model = model; self.system = system; self.messages = messages
        self.tools = tools; self.maxOutputTokens = maxOutputTokens; self.reasoning = reasoning
    }
}

public enum ModelEvent: Sendable, Equatable {
    case text(String)
    case toolCall(ToolCall)
    case usage(input: Int, output: Int)
    case finished(String)
    /// The model is still sending (thinking, or building a tool call): not silent, so not timed out.
    case working
}
