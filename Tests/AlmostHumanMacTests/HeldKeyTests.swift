import CoreGraphics
import Testing
@testable import AlmostHumanMac

// BUG-37, reproduced on the Mac: after cmd+n the system kept Command "held", so typed words acted as shortcuts.

private let modifiers: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskControl]

@Test func aShortcutLetsGoOfItsModifiers() {
    let e = MacDriver.keyEvents(45, [.maskCommand, .maskShift])
    #expect(e.count == 2)
    #expect(e.first?.flags.intersection(modifiers) == [.maskCommand, .maskShift])
    #expect(e.last?.flags.intersection(modifiers) == [])
}

@Test func typedTextCarriesNoModifiers() {
    let e = MacDriver.textEvents(Array("hi".utf16))
    #expect(e.count == 2 && e.allSatisfy { $0.flags.intersection(modifiers) == [] })
}
