import Foundation
import Testing
@testable import AlmostHumanCore

private func vec(_ a: Float, _ b: Float, _ c: Float = 0) -> [Float] { [a, b, c, 0] }

@Test func theSameDirectionIsTheSameVoice() {
    #expect(VoicePrint.distance(vec(1, 0), vec(2, 0)) < 0.0001)
    #expect(abs(VoicePrint.distance(vec(1, 0), vec(0, 1)) - 1) < 0.0001)
    #expect(VoicePrint.distance(vec(1, 0), [1, 0]) == .infinity)     // different sizes can't be compared
}

@Test func enrollingNeedsThreeClipsOfOneSize() {
    #expect(VoicePrint.enrolled([vec(1, 0), vec(1, 0.1)]) == nil)
    #expect(VoicePrint.enrolled([vec(1, 0), vec(1, 0.1), [1, 0]]) == nil)
    #expect(VoicePrint.enrolled([vec(1, 0), vec(1, 0.1), vec(1, 0.2)]) != nil)
}

@Test func theLimitFollowsHowMuchTheOwnerVaries() {
    let tight = VoicePrint.enrolled([vec(1, 0), vec(1, 0.01), vec(1, 0.02)])!
    #expect(tight.limit == VoicePrint.limitRange.lowerBound)
    let loose = VoicePrint.enrolled([vec(1, 0), vec(1, 1), vec(0, 1)])!
    #expect(loose.limit == VoicePrint.limitRange.upperBound)
}

@Test func theOwnerPassesAndAnotherVoiceDoesNot() {
    let print = VoicePrint.enrolled([vec(1, 0.05), vec(1, 0), vec(1, -0.05)])!
    #expect(print.isOwner(vec(1, 0.1)))
    #expect(!print.isOwner(vec(0, 1)))
    #expect(!print.isOwner(vec(-1, 0)))
}

@Test func onlyLongEnoughTalkIsJudgedAndAnswersToHerAreLetThrough() {
    #expect(!VoiceCheck.applies(seconds: 0.8, answeringHer: false))
    #expect(VoiceCheck.applies(seconds: 1.2, answeringHer: false))
    #expect(!VoiceCheck.applies(seconds: 5, answeringHer: true))
}

@Test func theStoredPrintRoundTripsAndIsPrivate() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("vp-\(UUID()).json")
    defer { VoicePrintStore.remove(at: url) }
    let p = VoicePrint(clips: [vec(1, 2), vec(3, 4), vec(5, 6)], limit: 0.4)
    try VoicePrintStore.save(p, to: url)
    #expect(VoicePrintStore.load(from: url) == p)
    let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    #expect(mode == 0o600)
    VoicePrintStore.remove(at: url)
    #expect(VoicePrintStore.load(from: url) == nil)
}

@Test func theQuietAroundASentenceIsTrimmedOff() {
    let quiet = [Float](repeating: 0.001, count: 16_000)           // 1 s of room
    let speech = (0..<24_000).map { Float(sin(Double($0) * 0.05)) * 0.3 }
    let trimmed = (quiet + speech + quiet).trimmedToSpeech()
    #expect(trimmed.count >= 24_000 && trimmed.count <= 24_000 + 3_200)
    #expect([Float](repeating: 0, count: 100).trimmedToSpeech().count == 100)     // nothing to trim to
}

@Test func oldSettingsWithoutOnlyMyVoiceKeepItOn() throws {
    let v = try JSONDecoder().decode(VoiceSettings.self, from: Data(#"{"voice":"af_heart"}"#.utf8))
    #expect(v.onlyMyVoice)
}
