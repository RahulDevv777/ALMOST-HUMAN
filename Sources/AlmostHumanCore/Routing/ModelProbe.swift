import Foundation

public struct ProbeResult: Codable, Sendable, Equatable {
    public var streams: Bool
    public var toolCalls: Bool
    public var images: Bool
    public var error: String?

    public init(streams: Bool, toolCalls: Bool, images: Bool, error: String?) {
        self.streams = streams; self.toolCalls = toolCalls; self.images = images; self.error = error
    }
}

/// Checks once whether a model can stream, call a tool correctly and see an image, so a model that
/// can't use tools never becomes Almost Human's main brain.
public enum ModelProbe {
    /// A solid red 8×8 PNG.
    static let redSquare = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAEklEQVR4nGP4z8CAFWEXHbQSACj/P8Fu7N9hAAAAAElFTkSuQmCC")!

    public static func run(_ client: ModelClient, model: String) async -> ProbeResult {
        var result = ProbeResult(streams: false, toolCalls: false, images: false, error: nil)

        let add = ToolDeclaration(name: "probe_add", description: "Adds two whole numbers.",
                                  parameters: .object(["a": .integer(), "b": .integer()], required: ["a", "b"]))
        do {
            for try await e in client.stream(ModelRequest(model: model, system: "You are a test harness. Follow instructions exactly.",
                                                         messages: [.user("Call probe_add with a=2 and b=3. Do not answer in text.")], tools: [add])) {
                result.streams = true
                if case .toolCall(let c) = e, c.name == "probe_add", c.arguments["a"]?.intValue == 2, c.arguments["b"]?.intValue == 3 {
                    result.toolCalls = true
                }
            }
        } catch {
            result.error = "\(error)"
        }

        do {
            var reply = ""
            let msg = ChatMessage.user("What colour is this square? Answer with one word.", images: [ImageData(mimeType: "image/png", data: redSquare)])
            for try await e in client.stream(ModelRequest(model: model, system: "", messages: [msg], tools: [])) {
                result.streams = true
                if case .text(let t) = e { reply += t }
            }
            result.images = reply.lowercased().contains("red")
        } catch {
            result.error = result.error ?? "\(error)"
        }
        return result
    }
}
