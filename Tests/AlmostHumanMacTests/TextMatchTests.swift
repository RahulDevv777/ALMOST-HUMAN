import CoreGraphics
import Testing
@testable import AlmostHumanMac

private func c(_ id: Int, _ role: String, _ text: String, enabled: Bool = true, y: CGFloat = 0) -> UIControl {
    UIControl(id: id, role: role, text: text, value: nil, enabled: enabled, frame: CGRect(x: 0, y: y, width: 50, height: 20), secure: false)
}

@Test func prefersButtonsAndExactMatches() {
    let list = [c(1, "AXCell", "Reply to all"), c(2, "AXButton", "Reply"), c(3, "AXLink", "Replying tips")]
    let m = TextMatch.best("reply", in: list)
    #expect(m?.control.id == 2)
    #expect(m?.note != nil)
}

@Test func nearBreaksTies() {
    let list = [c(1, "AXButton", "Delete", y: 0), c(2, "AXButton", "Delete", y: 300)]
    #expect(TextMatch.best("Delete", in: list, nearFrames: [CGRect(x: 0, y: 290, width: 50, height: 20)])?.control.id == 2)
}

@Test func noMatchIsNil() {
    #expect(TextMatch.best("Send", in: [c(1, "AXButton", "Cancel")]) == nil)
}

@Test func disabledLosesToEnabled() {
    let list = [c(1, "AXButton", "Save", enabled: false), c(2, "AXButton", "Save")]
    #expect(TextMatch.best("save", in: list)?.control.id == 2)
}
