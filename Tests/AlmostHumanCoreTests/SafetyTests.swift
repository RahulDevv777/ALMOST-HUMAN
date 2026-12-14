import Foundation
import Testing
@testable import AlmostHumanCore

private let home = FileManager.default.homeDirectoryForCurrentUser.path

@Test func secretsAreBlocked() {
    #expect(PathRules.check("~/.ssh/id_ed25519", mode: .read, home: home).verdict.isBlock)
    #expect(PathRules.check("~/project/.env.local", mode: .read, home: home).verdict.isBlock)
}

@Test func secretFilesAreBlockedByName() {
    for name in ["Backup-codes-someone.txt", "google recovery codes.pdf", "passwords.csv", "my-2fa-codes.txt", "seed phrase.txt", "Recovery_Key.txt"] {
        #expect(PathRules.check("~/Downloads/\(name)", mode: .read, home: home).verdict.isBlock, "\(name)")
    }
    #expect(PathRules.check("~/Downloads/password-reset-guide-notes.md", mode: .read, home: home).verdict == .allow)
}

@Test func ordinaryReadIsAllowed() {
    #expect(PathRules.check("~/Documents/notes.txt", mode: .read, home: home).verdict == .allow)
}

@Test func writesFollowRules() {
    #expect(PathRules.check("~/.zshrc", mode: .write(exists: true), home: home).verdict.isBlock)
    #expect(PathRules.check("/etc/hosts", mode: .write(exists: true), home: home).verdict.isBlock)
    #expect(PathRules.check("~/Documents/a.txt", mode: .write(exists: true), home: home).verdict == .ask("You've already got a.txt in your Documents folder. Shall I replace what's in it?"))
    #expect(PathRules.check("~/Documents/new.txt", mode: .write(exists: false), home: home).verdict == .allow)
    #expect(PathRules.check("~/Notes/_raw/x.md", mode: .write(exists: false), home: home, readOnly: ["~/Notes/_raw"]).verdict.isBlock)
}

@Test func recursiveSearchRules() {
    // Owner (2026-12-02): any folder may be searched, the whole home folder included; not the disk root or Library.
    #expect(PathRules.check("~", mode: .readRecursive, home: home).verdict == .allow)
    #expect(PathRules.check("/", mode: .readRecursive, home: home).verdict.isBlock)
    #expect(PathRules.check("~/Library", mode: .readRecursive, home: home).verdict.isBlock)
}

@Test func symlinkIntoSecretsIsBlocked() throws {
    let base = URL(fileURLWithPath: home).appendingPathComponent("AssistantTest-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: base) }
    let secret = base.appendingPathComponent("vault/.ssh")
    try FileManager.default.createDirectory(at: secret, withIntermediateDirectories: true)
    try "k".write(to: secret.appendingPathComponent("key"), atomically: true, encoding: .utf8)
    let link = base.appendingPathComponent("innocent")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: secret)
    #expect(PathRules.check(link.appendingPathComponent("key").path, mode: .read, home: home).verdict.isBlock)
}

@Test func riskyLabels() {
    #expect(RiskyLabels.kind(of: "Delete post") == "delete")
    #expect(RiskyLabels.kind(of: "Enviar") == "enviar")
    #expect(RiskyLabels.kind(of: "Sender details") == nil)
    #expect(RiskyLabels.kind(of: "Save draft") == nil)
}

@Test func gateHonoursSettings() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    var s = SafetySettings(); s.actionsEnabled = false
    #expect(SafetyGate(settings: s, now: now).verdict(for: .act).isBlock)
    #expect(SafetyGate(settings: .init(), now: now).verdict(for: .outward(.sendMessage, summary: "Send?")) == .ask("Send?"))
    s = .init(); s.askOff[.sendMessage] = now.addingTimeInterval(60)
    #expect(SafetyGate(settings: s, now: now).verdict(for: .outward(.sendMessage, summary: "Send?")) == .allow)
    #expect(SafetyGate(settings: s, now: now).verdict(for: .outward(.pay, summary: "Pay?")) == .ask("Pay?"))
}

@Test func danglingSymlinkOutsideHomeIsBlocked() throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("almost-human-link-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    let dir = URL(fileURLWithPath: PathRules.resolved(tmp.path))
    defer { try? FileManager.default.removeItem(at: tmp) }
    let link = dir.appendingPathComponent("trap.txt")
    try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "/etc/almost-human-nope/never.txt")
    #expect(PathRules.check(dir.appendingPathComponent("fine.txt").path, mode: .write(exists: false), home: NSHomeDirectory()).verdict == .allow)
    #expect(PathRules.check(link.path, mode: .write(exists: false), home: NSHomeDirectory()).verdict.isBlock)
}

@Test func firefoxAndConfigTokensAreSecret() {
    for p in ["~/Library/Application Support/Firefox/Profiles/x.default/logins.json",
              "~/Library/Application Support/Firefox/Profiles/x.default/key4.db",
              "~/Library/Application Support/Firefox/Profiles/x.default/cookies.sqlite",
              "~/.config/some-cli/token", "~/.config/tool/credentials.json", "~/.config/app/auth.json", "~/.config/hub/hosts.yml"] {
        #expect(PathRules.check(p, mode: .read, home: "/Users/x").verdict.isBlock, "\(p)")
    }
    #expect(!PathRules.check("~/.config/app/settings.json", mode: .read, home: "/Users/x").verdict.isBlock)
}

// Review M4: the trailing-space lookup can't be used to slip past the secret rules.
@Test func paddedNamesStillCountAsSecrets() throws {
    let tmp = URL(fileURLWithPath: PathRules.resolved(FileManager.default.temporaryDirectory.path)).appendingPathComponent("almost-human-pad-\(UUID())")
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }
    try "k".write(to: tmp.appendingPathComponent("id_rsa "), atomically: true, encoding: .utf8)
    #expect(PathRules.check(tmp.path + "/id_rsa", mode: .read, home: NSHomeDirectory()).verdict.isBlock)
}
