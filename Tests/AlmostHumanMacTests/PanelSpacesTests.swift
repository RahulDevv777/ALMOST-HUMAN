import AppKit
import Testing
@testable import AlmostHumanMac

// Owner, 2026-12-12: "it should be universal". With `.stationary`, leaving a full-screen app left the pill on one desktop.
@Test func herPanelsFollowTheOwnerToEveryDesktopAndFullScreen() {
    #expect(Panels.everywhere.contains(.canJoinAllSpaces))
    #expect(Panels.everywhere.contains(.fullScreenAuxiliary))
    #expect(!Panels.everywhere.contains(.stationary))
}
