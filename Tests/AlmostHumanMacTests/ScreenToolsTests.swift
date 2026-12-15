import Foundation
import Testing
import AlmostHumanCore
@testable import AlmostHumanMac

struct FakeScreen: ScreenSource {
    func capture(_ target: String) async throws -> (image: Data, description: String) { (Data([1, 2]), "Safari — Apple (1440×900)") }
    func frontApp() async -> String? { "Safari" }
}

struct FakeOpener: Opener {
    func open(_ target: String, in app: String?) async throws -> String { "Opened \(target)." }
}

private func tool(_ name: String) -> ToolSpec { ScreenTools.make(screen: FakeScreen(), opener: FakeOpener()).first { $0.name == name }! }

@Test func fitKeepsAspect() {
    let s = ImageScaler.fit(width: 3024, height: 1964)
    #expect(s.width == 1568 && s.height == 1018)
}

@Test func smallImagesUnchanged() {
    let s = ImageScaler.fit(width: 800, height: 600)
    #expect(s.width == 800 && s.height == 600)
}

@Test func lookReturnsImage() async throws {
    let r = try await tool("look").run(.object([:]), ToolContext(turn: 1, callID: "c"))
    #expect(r.status == .ok && r.text == "Safari — Apple (1440×900)" && r.images.count == 1)
    #expect(r.images[0].mimeType == "image/jpeg")
}

@Test func openIsAnAction() {
    #expect(tool("open").classify(.object(["target": .string("Safari")])) == .act)
}

@Test func lookIsObserve() {
    #expect(tool("look").classify(.object([:])) == .observe)
}

@Test func openRefusesSecretsAndScripts() {
    let home = NSHomeDirectory()
    #expect(MacOpener.refusal(path: home + "/.ssh/id_rsa", home: home) != nil)
    #expect(MacOpener.refusal(path: home + "/Desktop/run.command", home: home) != nil)
    #expect(MacOpener.refusal(path: home + "/Downloads/setup.pkg", home: home) != nil)
    #expect(MacOpener.refusal(path: home + "/Documents/report.pdf", home: home) == nil)
}

@Test func finderAndICloudDriveOpenByName() {
    // Owner's log, 2026-12-15: "Finder" and "iCloud Drive" weren't found by name.
    #expect(MacOpener.findApp("Finder") != nil)
    #expect(MacOpener.place("iCloud Drive", home: "/Users/x") == "/Users/x/Library/Mobile Documents/com~apple~CloudDocs")
    #expect(MacOpener.place("my downloads folder", home: "/Users/x") == "/Users/x/Downloads")
    #expect(MacOpener.place("Safari", home: "/Users/x") == nil)
}

// 2026-12-15: "open Gmail" failed ("I can't find an app… called Gmail") and cost the owner a round trip.
@Test func webAppsWithoutAMacAppOpenTheirSite() {
    #expect(MacOpener.webApp("Gmail")?.absoluteString == "https://mail.google.com")
    #expect(MacOpener.webApp("my YouTube")?.absoluteString == "https://www.youtube.com")
    #expect(MacOpener.webApp("Google Docs")?.absoluteString == "https://docs.google.com")
    #expect(MacOpener.webApp("Pages") == nil)
}
