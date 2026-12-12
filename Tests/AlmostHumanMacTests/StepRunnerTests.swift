import CoreGraphics
import AlmostHumanCore
import Testing
@testable import AlmostHumanMac

private func win(_ kids: [FakeNode]) -> FakeNode { FakeNode("AXWindow", title: "W", children: kids) }
private func step(_ json: String) -> Step { Step.parse(try! JSONValue(parsing: json))! }

@Test func clickTextPressesMatch() async {
    let send = FakeNode("AXButton", title: "Send")
    let r = await StepRunner(driver: FakeDriver([win([send])])).run([step(#"{"do":"click_text","text":"Send"}"#)], target: "front", approvedRisky: true)
    #expect(send.pressed == 1 && r.status == .ok)
}

@Test func fillReadsBack() async {
    let to = FakeNode("AXTextField", title: "To"); to.acceptsValue = false
    let r = await StepRunner(driver: FakeDriver([win([to])])).run([step(#"{"do":"fill","field":"To","text":"priya@x.com"}"#)], target: "front")
    #expect(r.status == .unverified)
}

@Test func fillSetsValue() async {
    let to = FakeNode("AXTextField", title: "To")
    let r = await StepRunner(driver: FakeDriver([win([to])])).run([step(#"{"do":"fill","field":"To","text":"priya@x.com"}"#)], target: "front")
    #expect(to.value == "priya@x.com" && r.status == .ok)
}

@Test func refusesSecureField() async {
    let pw = FakeNode("AXTextField", title: "Password"); pw.subrole = "AXSecureTextField"
    let r = await StepRunner(driver: FakeDriver([win([pw])])).run([step(#"{"do":"fill","field":"Password","text":"x"}"#)], target: "front")
    #expect(r.status == .failed && r.text.contains("password field"))
    #expect(pw.value == nil)
}

@Test func refusesWhenNotFrontmost() async {
    let d = FakeDriver([win([])]); d.front = false
    let r = await StepRunner(driver: d).run([step(#"{"do":"type","text":"hello"}"#)], target: "front")
    #expect(r.status == .failed && d.typed.isEmpty)
}

@Test func stepsMatchByWordsAtRunTime() async {
    let next = FakeNode("AXButton", title: "Next"), done = FakeNode("AXButton", title: "Done")
    let d = FakeDriver([win([next]), win([done])])
    let r = await StepRunner(driver: d).run([step(#"{"do":"click_text","text":"Next"}"#), step(#"{"do":"click_text","text":"Done"}"#)], target: "front")
    #expect(next.pressed == 1 && done.pressed == 1 && r.status == .ok)
}

@Test func visionFallbackClicksPoint() async {
    let d = FakeDriver([win([])]); d.visionPoint = CGPoint(x: 10, y: 20)
    let r = await StepRunner(driver: d).run([step(#"{"do":"click_text","text":"Subscribe"}"#)], target: "front")
    #expect(d.clicks == [CGPoint(x: 10, y: 20)] && r.status == .ok)
}

@Test func stopsAtFirstFailure() async {
    let send = FakeNode("AXButton", title: "Send")
    let r = await StepRunner(driver: FakeDriver([win([send])])).run([step(#"{"do":"click_text","text":"Nope"}"#), step(#"{"do":"click_text","text":"Send"}"#)], target: "front")
    #expect(r.status == .failed && send.pressed == 0)
}

@Test func choosePicksMenuItem() async {
    let item = FakeNode("AXMenuItem", title: "India")
    let popup = FakeNode("AXPopUpButton", title: "Country", children: [FakeNode("AXMenu", children: [item])])
    let r = await StepRunner(driver: FakeDriver([win([popup])])).run([step(#"{"do":"choose","field":"Country","option":"India"}"#)], target: "front")
    #expect(popup.pressed == 1 && item.pressed == 1 && r.status == .ok)
}

@Test func parsesKeyCombos() {
    let k = KeyCombo.parse("cmd+shift+a")
    #expect(k?.key == "a" && k?.cmd == true && k?.shift == true && k?.ctrl == false)
    #expect(KeyCombo.parse("Return")?.key == "return")
    #expect(KeyCombo.parse("hyper+x") == nil)
    #expect(KeyCombo.parse("cmd+banana") == nil)
}

@Test func riskyActualTargetNeedsApproval() async {
    let buy = FakeNode("AXButton", title: "Buy Now")
    let r = await StepRunner(driver: FakeDriver([win([buy])])).run([step(#"{"do":"click_text","text":"Now"}"#)], target: "front")
    #expect(r.status == .failed && buy.pressed == 0)
    let ok = await StepRunner(driver: FakeDriver([win([buy])])).run([step(#"{"do":"click_text","text":"Now"}"#)], target: "front", approvedRisky: true)
    #expect(ok.status == .ok && buy.pressed == 1)
}

@Test func riskyScreenWordsNeedApproval() async {
    let d = FakeDriver([win([])]); d.visionPoint = CGPoint(x: 5, y: 5); d.visionText = "Send"
    let r = await StepRunner(driver: d).run([step(#"{"do":"click_text","text":"end"}"#)], target: "front")
    #expect(r.status == .failed && d.clicks.isEmpty)
}

@Test func chooseWaitsForMenuAndIgnoresCells() async {
    let popup = FakeNode("AXPopUpButton", title: "Country")
    let cell = FakeNode("AXCell", title: "India")
    let item = FakeNode("AXMenuItem", title: "India")
    popup.onPress = { DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { popup.children = [FakeNode("AXMenu", children: [item])] } }
    let r = await StepRunner(driver: FakeDriver([win([popup, cell])])).run([step(#"{"do":"choose","field":"Country","option":"India"}"#)], target: "front")
    #expect(r.status == .ok && item.pressed == 1 && cell.pressed == 0)
}

@Test func scrollNeedsFront() async {
    let d = FakeDriver([win([])]); d.front = false
    let r = await StepRunner(driver: d).run([step(#"{"do":"scroll","direction":"down"}"#)], target: "front")
    #expect(r.status == .failed)
}

@Test func walkStopsAtNodeBudget() {
    let deep = (0..<50).map { _ in FakeNode("AXGroup", children: (0..<200).map { _ in FakeNode("AXGroup") }) }
    let r = UITree.controls(from: win(deep), maxNodes: 3000)
    #expect(r.truncated)
}

// BUG-14: TextEdit opens with no window; the key that makes one must still be pressed.
@Test func keyMakesTheFirstWindowThenTypes() async {
    let d = FakeDriver([win([])]); d.noWindowUntilKey = true
    let r = await StepRunner(driver: d).run([step(#"{"do":"key","key":"cmd+n"}"#), step(#"{"do":"type","text":"hello"}"#)], target: "TextEdit")
    #expect(d.keys == ["cmd+n"] && d.typed == ["hello"] && r.status == .ok)
}

@Test func noWindowStillStopsOtherSteps() async {
    let d = FakeDriver([win([])]); d.noWindowUntilKey = true
    let r = await StepRunner(driver: d).run([step(#"{"do":"type","text":"hello"}"#)], target: "TextEdit")
    #expect(d.typed.isEmpty && r.status == .failed && r.text.contains("no window"))
}

@Test func otherWindowErrorsStopEvenKeys() async {
    let d = FakeDriver([win([])]); d.windowError = HandsError(HandsTools.offReason)
    let r = await StepRunner(driver: d).run([step(#"{"do":"key","key":"cmd+n"}"#)], target: "Passwords")
    #expect(d.keys.isEmpty && r.status == .failed)
}
