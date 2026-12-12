import Testing
@testable import AlmostHumanMac

@Test func onlyARealClickByTheOwnerAnswers() {
    #expect(OwnerClick.isOwners(isMouseUp: true, sourcePID: 0, ownPID: 42))
    #expect(!OwnerClick.isOwners(isMouseUp: true, sourcePID: 42, ownPID: 42))   // her own click
    #expect(!OwnerClick.isOwners(isMouseUp: false, sourcePID: 0, ownPID: 42))   // a key press
    #expect(!OwnerClick.isOwners(isMouseUp: true, sourcePID: nil, ownPID: 42))  // no event: pressed by a script
}
