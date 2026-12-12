import Testing
@testable import AlmostHumanMac

// BUG-16: reading the keyboard layout off the main thread crashed Almost Human (2026-12-03 00:30, cmd+a).
// The guard is the compiler: usLayout() is main-actor only, so every caller has to hop there.
// This reads the layout only; it presses no key.
@Test func keyboardLayoutCanBeAskedFromABackgroundTask() async {
    await Task.detached { _ = await MacDriver.usLayout() }.value
}
