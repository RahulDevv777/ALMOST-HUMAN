import Foundation
import Testing
@testable import AlmostHumanCore

@Test func partsDrawInOrderAndAllFinish() {
    let t = InkTiming(parts: 5)
    #expect(t.progress(0, at: 0) == 0)
    #expect(t.progress(0, at: 0.05) > 0)
    #expect(t.progress(1, at: 0.05) == 0)
    for i in 0..<5 { #expect(t.progress(i, at: t.duration) == 1) }
    #expect(t.progress(4, at: -1) == 0 && t.progress(2, at: 99) == 1)
    #expect(t.progress(1, at: t.duration / 2) > t.progress(3, at: t.duration / 2))
}

@Test func aLongCardStillFinishesQuickly() {
    #expect(InkTiming.pace(40) == 2.4)
    #expect(InkTiming(parts: 40).duration <= 2.4 + 1e-9)
    #expect(InkTiming(parts: 1).progress(0, at: InkTiming(parts: 1).duration) == 1)
}
