/// Almost Human's wake and sleep sound with a trackpad tap ("Bubble", owner's pick 2026-12-11).
public enum Cue: Equatable, Sendable {
    case wake, sleep
    /// Her ears just closed on real words: she's on it.
    case gotIt

    /// Only on a real change: hidden → shown is `wake`, shown → hidden is `sleep`. Nothing when the owner turned
    /// sounds off.
    public static func on(wasAwake: Bool, isAwake: Bool, enabled: Bool) -> Cue? {
        guard enabled, wasAwake != isAwake else { return nil }
        return isAwake ? .wake : .sleep
    }
}

/// When the "got it" sound plays: new words that are not noise.
public enum GotIt {
    public static func should(heard: String) -> Bool { !heard.isEmpty && !Overheard.isNoise(heard) }
}
