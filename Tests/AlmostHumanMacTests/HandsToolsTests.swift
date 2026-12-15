import AlmostHumanCore
import Testing
@testable import AlmostHumanMac

private func tools() -> [ToolSpec] { HandsTools.make(driver: FakeDriver([FakeNode("AXWindow")]), listWindows: { ["Mail — Inbox (front)"] }) }
private func tool(_ n: String) -> ToolSpec { tools().first { $0.name == n }! }
private func args(_ s: String) -> JSONValue { try! JSONValue(parsing: s) }

@Test func riskyStepMakesWholeCallOutward() {
    let risk = tool("operate").classify(args(#"{"target":"Mail","steps":[{"do":"fill","field":"To","text":"a"},{"do":"click_text","text":"Send"}]}"#))
    #expect(risk == .outward(.riskyClick, summary: "Shall I press \"Send\" in Mail for you?"))
}

@Test func handsOffAppIsBlocked() {
    #expect(tool("operate").classify(args(#"{"target":"1Password","steps":[{"do":"click_text","text":"Copy"}]}"#)).isBlocked)
    #expect(tool("inspect").classify(args(#"{"target":"Keychain Access"}"#)).isBlocked)
}

@Test func plainStepsAreAct() {
    #expect(tool("operate").classify(args(#"{"steps":[{"do":"click_text","text":"Compose"}]}"#)) == .act)
    #expect(tool("inspect").classify(args("{}")) == .observe)
    #expect(tool("windows").classify(args("{}")) == .observe)
}

@Test func schemaHasItemsAndEnum() {
    let schema = tool("operate").declaration.parameters.jsonValue()
    #expect(schema["properties"]?["steps"]?["items"]?["properties"]?["do"]?["enum"]?.arrayValue?.count == Step.Kind.allCases.count)
}

@Test func submittingKeysAskOnlyInEmail() {
    // Owner's rule (2026-12-02): typing, searching, Return and Send don't ask — except in email.
    let safari = HandsTools.make(driver: FakeDriver([FakeNode("AXWindow")]), listWindows: { ["Safari — Sunrise songs - YouTube (front)"] }).first { $0.name == "operate" }!
    #expect(safari.classify(args(#"{"target":"Safari","steps":[{"do":"type","text":"sunrise"},{"do":"key","key":"return"}]}"#)) == .act)
    #expect(safari.classify(args(#"{"steps":[{"do":"click_at","x":1,"y":2}]}"#)) == .act)
    // Changed by the owner (2026-12-03, BUG-15): WhatsApp is only sent through send_message, never by hand.
    #expect(safari.classify(args(#"{"target":"WhatsApp","steps":[{"do":"click_text","text":"Send"}]}"#)) == .blocked(HandsTools.whatsAppReason))
    let gmail = HandsTools.make(driver: FakeDriver([FakeNode("AXWindow")]), listWindows: { ["Safari — Inbox (3) - Gmail (front)"] }).first { $0.name == "operate" }!
    #expect(gmail.classify(args(#"{"target":"Safari","steps":[{"do":"key","key":"return"}]}"#)) != .act)
    #expect(gmail.classify(args(#"{"steps":[{"do":"click_text","text":"Send"}]}"#)) != .act)
    #expect(tool("operate").classify(args(#"{"target":"Mail","steps":[{"do":"key","key":"cmd+shift+d"}]}"#)) != .act)
    #expect(tool("operate").classify(args(#"{"target":"Mail","steps":[{"do":"key","key":"return"}]}"#)) != .act)
}

@Test func deleteAndPayStillAskEverywhere() {
    let safari = HandsTools.make(driver: FakeDriver([FakeNode("AXWindow")]), listWindows: { ["Safari — Shop (front)"] }).first { $0.name == "operate" }!
    #expect(safari.classify(args(#"{"steps":[{"do":"click_text","text":"Delete"}]}"#)) != .act)
    #expect(safari.classify(args(#"{"steps":[{"do":"click_text","text":"Buy now"}]}"#)) != .act)
}

@Test func passwordAppsBlockedByBundle() {
    #expect(HandsTools.blocksApp(bundleID: "com.1password.1password", name: "1Password 8"))
    #expect(HandsTools.blocksApp(bundleID: "com.apple.keychainaccess", name: "Keychain Access"))
    #expect(HandsTools.blocksApp(bundleID: "com.apple.Passwords", name: "Passwords"))
    #expect(!HandsTools.blocksApp(bundleID: "com.apple.Safari", name: "Safari"))
}

@Test func sendingByHandSaysSoForAShortcut() {
    let t = HandsTools.make(driver: FakeDriver([FakeNode("AXWindow")]), listWindows: { ["Safari — Sunrise songs - YouTube (front)"] }).first { $0.name == "operate" }!
    #expect(t.sends(args(#"{"target":"Messages","steps":[{"do":"type","text":"hi"},{"do":"key","key":"return"}]}"#)) != nil)
    #expect(t.sends(args(#"{"target":"Slack","steps":[{"do":"click_text","text":"Send"}]}"#)) != nil)
    #expect(t.sends(args(#"{"steps":[{"do":"click_text","text":"Send"}]}"#)) != nil)
    // A search box in a browser is not a send.
    #expect(t.sends(args(#"{"target":"Safari","steps":[{"do":"type","text":"sunrise"},{"do":"key","key":"return"}]}"#)) == nil)
}

// Owner, 2026-12-15: the brain is no longer told to hold messages as drafts, so the app's own check is the only guard.
// Return (or a Send button) in any chat app must still ask; a search box must not.
@Test func pressingReturnInAChatAppAsksBeforeItSends() {
    let t = HandsTools.make(driver: FakeDriver([FakeNode("AXWindow")]), listWindows: { ["Slack — general (front)", "Messages — Alex", "Telegram — Alex"] }).first { $0.name == "operate" }!
    for app in ["Messages", "Slack", "Telegram", "Discord"] {
        let r = t.classify(args(#"{"target":"\#(app)","steps":[{"do":"type","text":"see you at five"},{"do":"key","key":"return"}]}"#))
        guard case .outward(.sendMessage, _) = r else { Issue.record("\(app): \(r)"); continue }
    }
    guard case .outward(.sendMessage, _) = t.classify(args(#"{"steps":[{"do":"type","text":"on my way"},{"do":"key","key":"enter"}]}"#)) else {
        Issue.record("the front chat app's Enter didn't ask"); return
    }
    #expect(t.classify(args(#"{"target":"Safari","steps":[{"do":"type","text":"weather"},{"do":"key","key":"return"}]}"#)) == .act)
}
