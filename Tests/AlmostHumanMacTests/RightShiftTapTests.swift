import Testing
@testable import AlmostHumanMac

private func down(_ t: Double, code: UInt16 = 60) -> KeyEvent { KeyEvent(kind: .flags(keyCode: code, rightShiftDown: code == 60), time: t) }
private func up(_ t: Double, code: UInt16 = 60) -> KeyEvent { KeyEvent(kind: .flags(keyCode: code, rightShiftDown: false), time: t) }

@Test func quickTapIsATap() {
    var d = RightShiftTap()
    do { let r = d.feed(down(0)); #expect(!r) }
    do { let r = d.feed(up(0.1)); #expect(r) }
}

@Test func longHoldIsNotATap() {
    var d = RightShiftTap()
    _ = d.feed(down(0))
    do { let r = d.feed(up(0.5)); #expect(!r) }
}

@Test func shiftWithOtherKeyIsNotATap() {
    var d = RightShiftTap()
    _ = d.feed(down(0))
    _ = d.feed(KeyEvent(kind: .keyDown, time: 0.05))
    do { let r = d.feed(up(0.1)); #expect(!r) }
    // and the next clean tap still works
    _ = d.feed(down(1))
    do { let r = d.feed(up(1.1)); #expect(r) }
}

@Test func leftShiftIsIgnored() {
    var d = RightShiftTap()
    do { let r = d.feed(KeyEvent(kind: .flags(keyCode: 56, rightShiftDown: false), time: 0)); #expect(!r) }
    do { let r = d.feed(KeyEvent(kind: .flags(keyCode: 56, rightShiftDown: false), time: 0.1)); #expect(!r) }
}

@Test func otherModifierDuringHoldCancels() {
    var d = RightShiftTap()
    _ = d.feed(down(0))
    _ = d.feed(KeyEvent(kind: .flags(keyCode: 55, rightShiftDown: true), time: 0.05)) // command pressed
    do { let r = d.feed(up(0.1)); #expect(!r) }
}
