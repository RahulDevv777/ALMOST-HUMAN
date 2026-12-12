import CoreGraphics
import Testing
@testable import AlmostHumanMac

private func window(_ kids: [UINode]) -> FakeNode { FakeNode("AXWindow", title: "W", children: kids) }

@Test func collectsControlsAndText() {
    let root = window([FakeNode("AXButton", title: "Send"), FakeNode("AXStaticText", value: "Hello there"),
                       FakeNode("AXGroup", children: [FakeNode("AXTextField", value: "abc")])])
    let r = UITree.controls(from: root)
    #expect(r.controls.map(\.text) == ["Send", "abc"])
    #expect(r.controls.map(\.id) == [1, 2])
    #expect(r.text == ["Hello there"])
    #expect(!r.truncated)
}

@Test func skipsZeroSizeNodes() {
    let hidden = FakeNode("AXButton", title: "Hidden"); hidden.frame = CGRect(x: 0, y: 0, width: 0, height: 0)
    #expect(UITree.controls(from: window([hidden])).controls.isEmpty)
}

@Test func marksSecureFields() {
    let pw = FakeNode("AXTextField", title: "Password"); pw.subrole = "AXSecureTextField"
    #expect(UITree.controls(from: window([pw])).controls.first?.secure == true)
}

@Test func listIsCapped() {
    let r = UITree.controls(from: window((0..<500).map { FakeNode("AXButton", title: "B\($0)") }))
    #expect(r.controls.count == 400 && r.truncated)
}

@Test func describeFormat() {
    let off = FakeNode("AXButton", title: "Delete"); off.enabled = false
    let r = UITree.controls(from: window([FakeNode("AXTextField", title: "To", value: "priya@x.com"), off, FakeNode("AXStaticText", value: "Draft")]))
    #expect(UITree.describe(r.controls, text: r.text, truncated: r.truncated)
        == "1. TextField \"To\" = \"priya@x.com\"\n2. Button \"Delete\" (disabled)\nText on screen:\nDraft")
}
