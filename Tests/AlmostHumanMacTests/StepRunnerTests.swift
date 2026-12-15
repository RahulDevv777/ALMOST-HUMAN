import Foundation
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

// Speed (2026-12-15): a step that never looks at the controls (a key, typing, scrolling, a wait, a click at a spot)
// must not walk the whole window first. Walking an app's window is the slow part of a step on a big app.
private final class CountingWindow: UINode, @unchecked Sendable {
    let role = "AXWindow", subrole: String? = nil, label: String? = nil, value: String? = nil, placeholder: String? = nil
    let enabled = true
    var title: String? { "W" }
    var frame: CGRect? { CGRect(x: 0, y: 0, width: 400, height: 300) }
    private(set) var walks = 0
    var children: [UINode] { walks += 1; return [] }
    func press() throws {}
    func setValue(_ s: String) throws {}
    func focus() throws {}
}

@Test func stepsThatNeedNoControlsDontWalkTheWindow() async {
    let window = CountingWindow()
    let d = FakeDriver([FakeNode("AXWindow")])
    d.trees = []   // not used: the driver below serves the counting window
    let driver = WindowServingDriver(window, base: d)
    let r = await StepRunner(driver: driver).run([step(#"{"do":"key","key":"cmd+l"}"#), step(#"{"do":"type","text":"hello"}"#),
                                                  step(#"{"do":"scroll","direction":"down"}"#), step(#"{"do":"wait","seconds":0}"#),
                                                  step(#"{"do":"click_at","x":5,"y":5}"#)], target: "front")
    #expect(r.status != .failed)
    // Only the closing "Now showing" read walks the window: once, not once per step.
    #expect(window.walks == 1)
}

/// Serves one given window and forwards everything else to a plain fake.
private final class WindowServingDriver: AppDriver, @unchecked Sendable {
    let window: UINode, base: FakeDriver
    init(_ w: UINode, base: FakeDriver) { window = w; self.base = base }
    func window(_ target: String) async throws -> (app: String, root: UINode) { (base.appName, window) }
    func bringToFront(_ app: String) async -> Bool { await base.bringToFront(app) }
    func frontApp() async -> String? { await base.frontApp() }
    func focused(_ target: String) async -> UINode? { await base.focused(target) }
    func key(_ combo: String) async throws { try await base.key(combo) }
    func type(_ text: String) async throws { try await base.type(text) }
    func scroll(_ direction: String, amount: Int, in frame: CGRect?) async throws { try await base.scroll(direction, amount: amount, in: frame) }
    func click(at point: CGPoint) async throws { try await base.click(at: point) }
    func findTextOnScreen(_ words: String, app: String) async throws -> (point: CGPoint, text: String)? { try await base.findTextOnScreen(words, app: app) }
}

// Owner, 2026-12-15: they want to see her work. Her hand marker goes to each button, field and spot before she acts there.
private final class Touches: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [CGRect] = []
    var all: [CGRect] { lock.withLock { list } }
    func add(_ r: CGRect) { lock.withLock { list.append(r) } }
}

@Test func herHandGoesToEachThingBeforeSheUsesIt() async {
    let ok = FakeNode("AXButton", title: "OK"); ok.frame = CGRect(x: 300, y: 200, width: 60, height: 24)
    let name = FakeNode("AXTextField", title: "Name"); name.frame = CGRect(x: 100, y: 120, width: 200, height: 22)
    let seen = Touches()
    let runner = StepRunner(driver: FakeDriver([win([name, ok])]), hand: { seen.add($0) })
    let r = await runner.run([step(#"{"do":"fill","field":"Name","text":"Alex"}"#), step(#"{"do":"click_text","text":"OK"}"#),
                              step(#"{"do":"click_at","x":40,"y":50}"#), step(#"{"do":"key","key":"cmd+s"}"#)], target: "front")
    #expect(r.status == .ok)
    #expect(seen.all == [name.frame!, ok.frame!, CGRect(x: 32, y: 42, width: 16, height: 16)])   // a key press has no spot
    #expect(ok.pressed == 1)
}

// 2026-12-16: "go back" in Safari pressed cmd+[ and the hands didn't know the key.
@Test func punctuationShortcutsArePressable() {
    for (combo, key) in [("cmd+[", "["), ("cmd+]", "]"), ("cmd+,", ","), ("cmd+.", "."), ("cmd+=", "="), ("cmd+-", "-"),
                         ("cmd++", "="), ("cmd+plus", "="), ("cmd+shift+/", "/"), ("cmd+leftbracket", "["), ("cmd+`", "`")] {
        let k = KeyCombo.parse(combo)
        #expect(k?.key == key && k?.cmd == true, "\(combo)")
        #expect(MacDriver.keyCodes[key] != nil, "\(key)")
    }
    #expect(KeyCombo.parse("cmd+shift+/")?.shift == true)
    // Every key the parser accepts can be pressed.
    for key in KeyCombo.keys { #expect(MacDriver.keyCodes[key] != nil, "\(key)") }
}

// 2026-12-16: "close Safari" pressed cmd+q, read the window while Safari was still going, and pressed it again.
@Test func quittingAnAppSaysItHasQuit() async {
    let d = FakeDriver([win([FakeNode("AXButton", title: "Reload")])]); d.appName = "Safari"; d.quitsOn = "cmd+q"
    let r = await StepRunner(driver: d).run([step(#"{"do":"key","key":"cmd+q"}"#)], target: "Safari")
    #expect(r.status == .ok)
    #expect(r.text.contains("Safari has quit") && !r.text.contains("Now showing"), "\(r.text)")
    // Other keys read the window as before.
    let other = FakeDriver([win([FakeNode("AXButton", title: "Reload")])]); other.appName = "Safari"
    let n = await StepRunner(driver: other).run([step(#"{"do":"key","key":"cmd+n"}"#)], target: "Safari")
    #expect(!n.text.contains("has quit") && n.text.contains("Now showing"))
}
