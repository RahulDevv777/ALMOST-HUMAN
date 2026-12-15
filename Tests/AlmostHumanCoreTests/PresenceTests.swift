import Foundation
import Testing
@testable import AlmostHumanCore

private func pick(awake: Bool = true, mode: PresenceMode = .notchAndOrb, _ big: Presence.Big = []) -> Presence {
    Presence.choose(awake: awake, mode: mode, big: big)
}

@Test func asleepShowsNothing() {
    #expect(pick(awake: false) == .none)
    #expect(pick(awake: false, mode: .orbOnly) == .none)
}

@Test func quickThingsStayInTheNotch() {
    #expect(pick() == .notch)
}

@Test func bigThingsBringTheOrbDown() {
    for big: Presence.Big in [.board, .card, .question, .typeBox, .error, .notice, .pinned] {
        #expect(pick(big) == .orb, "\(big)")
    }
}

@Test func aQuestionShowsEvenWhileSheIsAsleep() {
    // A yes/no card or the type box can be waiting while her state is hidden: she must still be seen.
    #expect(pick(awake: false, .question) == .orb)
    #expect(pick(awake: false, .typeBox) == .orb)
}

@Test func orbOnlyIsTheOldWay() {
    #expect(pick(mode: .orbOnly) == .orb)
    #expect(pick(mode: .orbOnly, .board) == .orb)
}

@Test func anOlderSettingsFileStartsInTheNotch() throws {
    let old = #"{"voice":"af_heart","speed":1,"wakeWord":true,"interrupt":true,"look":"calm"}"#
    let v = try JSONDecoder().decode(VoiceSettings.self, from: Data(old.utf8))
    #expect(v.presence == .notchAndOrb)
    var s = VoiceSettings(); s.presence = .orbOnly
    let back = try JSONDecoder().decode(VoiceSettings.self, from: JSONEncoder().encode(s))
    #expect(back.presence == .orbOnly)
}

@Test func wordsShowOnScreenUnlessTurnedOff() throws {
    #expect(VoiceSettings().showWords)
    let old = #"{"voice":"af_heart","look":"calm"}"#
    #expect(try JSONDecoder().decode(VoiceSettings.self, from: Data(old.utf8)).showWords)
    var s = VoiceSettings(); s.showWords = false
    #expect(try !JSONDecoder().decode(VoiceSettings.self, from: JSONEncoder().encode(s)).showWords)
}

@Test func onAFreshWakeSheAppearsWhenHerEarsAreOpen() {
    #expect(Presence.choose(awake: true, mode: .notchAndOrb, big: [], earsReady: false, showing: false) == .none)
    #expect(Presence.choose(awake: true, mode: .notchAndOrb, big: [], earsReady: true, showing: false) == .notch)
    #expect(Presence.choose(awake: true, mode: .orbOnly, big: [], earsReady: false, showing: false) == .none)
}

@Test func onceShowingSheStaysWhileTheMicReopens() {
    #expect(Presence.choose(awake: true, mode: .notchAndOrb, big: [], earsReady: false, showing: true) == .notch)
    // Something big (a question, an error) never waits for the mic.
    #expect(Presence.choose(awake: true, mode: .notchAndOrb, big: [.error], earsReady: false, showing: false) == .orb)
}

@Test func herSoundPlaysOnlyWhenSheWakesOrSleeps() {
    #expect(Cue.on(wasAwake: false, isAwake: true, enabled: true) == .wake)
    #expect(Cue.on(wasAwake: true, isAwake: false, enabled: true) == .sleep)
    // Listening → thinking → speaking is not a wake.
    #expect(Cue.on(wasAwake: true, isAwake: true, enabled: true) == nil)
    #expect(Cue.on(wasAwake: false, isAwake: false, enabled: true) == nil)
    // Owner turned it off.
    #expect(Cue.on(wasAwake: false, isAwake: true, enabled: false) == nil)
}

@Test func oldSettingsWithoutSoundKeepSoundOn() throws {
    let v = try JSONDecoder().decode(VoiceSettings.self, from: Data(#"{"voice":"am_adam","showWords":false}"#.utf8))
    #expect(v.sounds && !v.showWords)
}

@Test func sheStaysQuietForAMinuteAfterBeingPutAway() {
    let closed = Date(timeIntervalSince1970: 1_000)
    #expect(Unprompted.mayTalk(closedAt: nil, now: closed))
    #expect(!Unprompted.mayTalk(closedAt: closed, now: closed.addingTimeInterval(1)))
    #expect(!Unprompted.mayTalk(closedAt: closed, now: closed.addingTimeInterval(59)))
    #expect(Unprompted.mayTalk(closedAt: closed, now: closed.addingTimeInterval(60)))
}

// Plan 2026-12-15 (E): the dot that shows where she clicks is on unless turned off, and an old settings file keeps it on.
@Test func herHandShowsUnlessTurnedOff() throws {
    #expect(VoiceSettings().showHand)
    #expect(try JSONDecoder().decode(VoiceSettings.self, from: Data(#"{"voice":"af_heart"}"#.utf8)).showHand)
    var s = VoiceSettings(); s.showHand = false
    #expect(try !JSONDecoder().decode(VoiceSettings.self, from: JSONEncoder().encode(s)).showHand)
}
