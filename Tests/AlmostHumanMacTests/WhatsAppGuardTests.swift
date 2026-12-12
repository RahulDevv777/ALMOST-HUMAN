import AlmostHumanCore
import Testing
@testable import AlmostHumanMac

// BUG-15: on 2026-12-03 Almost Human worked WhatsApp by hand and the message went into a group chat.
private func blocked(_ json: String, windows: [String] = []) -> Bool {
    if case .blocked = HandsTools.classifyOperate(try! JSONValue(parsing: json), windows: windows) { return true }
    return false
}
private func step(_ json: String) -> Step { Step.parse(try! JSONValue(parsing: json))! }

@Test func whatsAppIsNeverSentByHand() {
    #expect(blocked(#"{"target":"WhatsApp","steps":[{"do":"type","text":"hi"},{"do":"key","key":"return"}]}"#))
    #expect(blocked("{\"target\":\"\u{200E}WhatsApp\",\"steps\":[{\"do\":\"click_at\",\"x\":500,\"y\":600}]}"))
    #expect(blocked(#"{"target":"front","steps":[{"do":"type","text":"hi\n"}]}"#, windows: ["\u{200E}WhatsApp (front)"]))
    #expect(blocked(#"{"steps":[{"do":"click_text","text":"Send"}]}"#, windows: ["Safari — WhatsApp (front)"]))
}

@Test func readingWhatsAppAndOtherAppsStillWork() {
    #expect(!blocked(#"{"target":"WhatsApp","steps":[{"do":"click_text","text":"Priya"},{"do":"scroll","direction":"down"}]}"#))
    #expect(!blocked(#"{"target":"Safari","steps":[{"do":"key","key":"return"}]}"#, windows: ["Safari — Weather (front)"]))
    #expect(!blocked(#"{"target":"Notes","steps":[{"do":"key","key":"return"}]}"#, windows: ["Notes — WhatsApp ideas (front)"]))
}

@Test func runnerRefusesReturnWhenTheFrontAppTurnsOutToBeWhatsApp() async {
    let d = FakeDriver([FakeNode("AXWindow", title: "W")]); d.appName = "\u{200E}WhatsApp"
    let r = await StepRunner(driver: d).run([step(#"{"do":"key","key":"return"}"#)], target: "front", allowSend: true)
    #expect(d.keys.isEmpty && r.status == .failed && r.text.contains("send_message"))
}

@Test func runnerRefusesAClickAtOnWhatsAppWeb() async {
    let d = FakeDriver([FakeNode("AXWindow", title: "W")]); d.appName = "Safari"; d.windowTitle = "(2) WhatsApp"
    let r = await StepRunner(driver: d).run([step(#"{"do":"click_at","x":1,"y":1}"#)], target: "front")
    #expect(d.clicks.isEmpty && r.status == .failed)
}

@Test func hiddenMarksDoNotUnblockAPasswordApp() {
    #expect(HandsTools.isHandsOff("\u{200E}Passwords"))
}
