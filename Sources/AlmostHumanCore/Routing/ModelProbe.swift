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
    /// A solid red 64×64 PNG. Not smaller: some services refuse a picture under 32 pixels, which read as "cannot see".
    static let redSquare = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAIAAAAlC+aJAAAAS0lEQVR42u3PQQkAAAgAsetfWiP4FgYrsKZeS0BAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEDgsqnc8OJg6Ln3AAAAAElFTkSuQmCC")!

    public static func run(_ client: ModelClient, model: String,
                           isolation: isolated (any Actor)? = #isolation,
                           wait: (Double) async -> Void = { try? await Task.sleep(for: .seconds($0)) }) async -> ProbeResult {
        var result = ProbeResult(streams: false, toolCalls: false, images: false, error: nil)

        let add = ToolDeclaration(name: "probe_add", description: "Adds two whole numbers.",
                                  parameters: .object(["a": .integer(), "b": .integer()], required: ["a", "b"]))
        // A check cut off by the service's speed limit says nothing about the model: wait as told, and check again.
        func patiently(_ check: () async throws -> Void) async {
            for attempt in 1...3 {
                do { return try await check() } catch {
                    if attempt < 3, case ProviderError.rateLimited(let after) = error {
                        await wait(min(after ?? 15, 45) + 1)
                        continue
                    }
                    result.error = result.error ?? "\(error)"
                    return
                }
            }
        }

        await patiently {
            for try await e in client.stream(ModelRequest(model: model, system: "You are a test harness. Follow instructions exactly.",
                                                         messages: [.user("Call probe_add with a=2 and b=3. Do not answer in text.")], tools: [add])) {
                result.streams = true
                if case .toolCall(let c) = e, c.name == "probe_add", c.arguments["a"]?.intValue == 2, c.arguments["b"]?.intValue == 3 {
                    result.toolCalls = true
                }
            }
        }

        await patiently {
            var reply = ""
            let msg = ChatMessage.user("What colour is this square? Answer with one word.", images: [ImageData(mimeType: "image/png", data: redSquare)])
            for try await e in client.stream(ModelRequest(model: model, system: "", messages: [msg], tools: [])) {
                result.streams = true
                if case .text(let t) = e { reply += t }
            }
            result.images = reply.lowercased().contains("red")
        }
        return result
    }
}
