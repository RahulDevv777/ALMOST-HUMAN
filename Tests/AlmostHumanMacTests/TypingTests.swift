import AlmostHumanCore
import Testing
@testable import AlmostHumanMac

// BUG-37: typing came back "ok" while nothing appeared.

private func win() -> FakeNode { FakeNode("AXWindow", title: "Open") }
private let hello = Step.parse(try! JSONValue(parsing: #"{"do":"type","text":"hi good morning"}"#))!

@Test func typingThatLandsIsOk() async {
    let d = FakeDriver([win()])
    let r = await StepRunner(driver: d).run([hello], target: "front")
    #expect(r.status == .ok && d.focus?.value == "hi good morning")
}

@Test func autoCapitalsStillCount() async {
    let d = FakeDriver([win()]); d.onType = { _ in "Hi good morning" }
    #expect(await StepRunner(driver: d).run([hello], target: "front").status == .ok)
}

@Test func typingWithNoTextFieldIsNotCalledDone() async {
    let d = FakeDriver([win()]); d.focus = nil
    let r = await StepRunner(driver: d).run([hello], target: "front")
    // Still typed (some apps don't report their field), but never reported as done.
    #expect(r.status == .unverified && d.typed == ["hi good morning"] && r.text.contains("cmd+n"))
}

@Test func textThatWasAlreadyThereIsNotProof() async {
    let d = FakeDriver([win()]); d.focus = FakeNode("AXTextArea", value: "hi good morning"); d.onType = { _ in "" }
    #expect(await StepRunner(driver: d).run([hello], target: "front").status == .unverified)
}

@Test func aPasswordFieldIsNotReadBack() async {
    let d = FakeDriver([win()]); let f = FakeNode("AXTextField"); f.subrole = "AXSecureTextField"; d.focus = f
    #expect(await StepRunner(driver: d).run([hello], target: "front").status == .unverified)
}

@Test func textEditsOpenWindowGetsANewDocumentFirst() async {
    // BUG-37, seen on screen: a fresh TextEdit shows its Open window, with no document to type into.
    let new = FakeNode("AXButton", title: "New Document")
    let open = FakeNode("AXWindow", title: "Open", children: [new])
    let d = FakeDriver([open]); d.focus = nil
    new.onPress = { d.focus = FakeNode("AXTextArea") }
    let r = await StepRunner(driver: d).run([hello], target: "TextEdit")
    #expect(new.pressed == 1 && r.status == .ok && d.focus?.value == "hi good morning")
}

@Test func newDocumentIsNotPressedElsewhere() async {
    let new = FakeNode("AXButton", title: "New Document")
    let d = FakeDriver([FakeNode("AXWindow", title: "Drive", children: [new])]); d.focus = nil
    _ = await StepRunner(driver: d).run([hello], target: "front")
    #expect(new.pressed == 0)
}
