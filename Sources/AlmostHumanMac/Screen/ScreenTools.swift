import Foundation
import AlmostHumanCore

/// Takes a picture of the screen, a window or an app.
public protocol ScreenSource: Sendable {
    /// JPEG data and a short description like "Safari — Apple (1440×900)".
    func capture(_ target: String) async throws -> (image: Data, description: String)
    func frontApp() async -> String?
}

/// Opens apps, files, folders and web links.
public protocol Opener: Sendable {
    func open(_ target: String, in app: String?) async throws -> String
}

/// Almost Human's `look` and `open` tools.
public enum ScreenTools {
    public static func make(screen: ScreenSource, opener: Opener) -> [ToolSpec] {
        let look = ToolSpec(
            declaration: ToolDeclaration(
                name: "look",
                description: "See the owner's screen. target: 'front' (the window they're working in; the default, use it for 'this' or 'here'), 'screen' (everything), or an app's name like 'Safari' or 'Notes'.",
                parameters: .object(["target": .string("front, screen, or an app name")])),
            timeout: .seconds(20),
            classify: { _ in .observe },
            run: { args, _ in
                let target = args["target"]?.stringValue ?? "front"
                let shot = try await screen.capture(target.isEmpty ? "front" : target)
                return ToolResult(status: .ok, text: shot.description, images: [ImageData(mimeType: "image/jpeg", data: shot.image)])
            })

        let open = ToolSpec(
            declaration: ToolDeclaration(
                name: "open",
                description: "Open an app by name ('Safari', 'Notes'), a web address ('youtube.com', 'https://…'), an email link (mailto:), or a file or folder ('~/Downloads'). Set app to open a link or file in a particular app. To search a site or play something, open its search address straight away (YouTube: https://www.youtube.com/results?search_query=sunrise+songs), then click the first result's title with operate.",
                parameters: .object(["target": .string("What to open"), "app": .string("Optional: the app to open it in")], required: ["target"])),
            timeout: .seconds(20),
            classify: { _ in .act },
            run: { args, _ in
                let target = args["target"]?.stringValue ?? ""
                return .ok(try await opener.open(target, in: args["app"]?.stringValue))
            })

        return [look, open]
    }
}
