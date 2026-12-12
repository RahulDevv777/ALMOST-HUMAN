import Foundation
import Testing
@testable import AlmostHumanCore

@Test func focusCommandsAreRead() {
    #expect(FocusRequest.read("focus for 25 minutes") == .start(minutes: 25))
    #expect(FocusRequest.read("Hey Almost Human, focus for twenty minutes.") == .start(minutes: 20))
    #expect(FocusRequest.read("Okay, focus for twenty-five minutes") == .start(minutes: 25))
    #expect(FocusRequest.read("Start focus mode") == .start(minutes: 25))
    #expect(FocusRequest.read("focus for an hour") == .start(minutes: 60))
    #expect(FocusRequest.read("focus for half an hour") == .start(minutes: 30))
    #expect(FocusRequest.read("focus mode for 2 hours") == .start(minutes: 120))
    #expect(FocusRequest.read("stop focus") == .stop)
    #expect(FocusRequest.read("End focus mode.") == .stop)
    #expect(FocusRequest.read("add Videos and Chat App to my distractions") == .add(["Videos", "Chat App"]))
    #expect(FocusRequest.read("Add videos to my distraction list.") == .add(["videos"]))
    #expect(FocusRequest.read("remove videos from my distractions") == .remove("videos"))
    #expect(FocusRequest.read("what are my distractions?") == .list)
}

@Test func otherRequestsAreNotFocusCommands() {
    for words in ["focus the Safari window", "turn on do not disturb", "focus for 25 minutes and send a message to Alex",
                  "don't stop focus", "what is focus mode", "focus for 900 minutes", "focus for 0 minutes", "focus",
                  "stop", "add milk to my shopping list", "remember that videos are my distractions"] {
        #expect(FocusRequest.read(words) == nil, "\(words)")
    }
}

private let t0 = Date(timeIntervalSince1970: 1_000_000)
private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }
private let videos = FocusFront(app: "Safari", isBrowser: true, host: "m.videos.example", title: "A page")
private let work = FocusFront(app: "Notes")

@Test func aNudgeComesAfterAStayAndRepeatsLater() {
    var s = FocusSession(minutes: 25, list: ["videos"], now: t0)
    #expect(s.look(videos, now: at(5)) == nil)
    #expect(s.look(videos, now: at(10)) == nil)
    #expect(s.look(videos, now: at(15)) == .nudge(level: 1))
    // Not said (she was busy): still due.
    #expect(s.look(videos, now: at(20)) == .nudge(level: 1))
    s.said(.nudge(level: 1), now: at(20))
    #expect(s.drifts == 1)
    #expect(s.look(videos, now: at(199)) == nil)
    #expect(s.look(videos, now: at(200)) == .nudge(level: 2))
    s.said(.nudge(level: 2), now: at(200))
    #expect(s.drifts == 1)
}

@Test func comingBackIsANewDriftButNotWithinAMinute() {
    var s = FocusSession(minutes: 25, list: ["videos"], now: t0)
    _ = s.look(videos, now: at(0)); #expect(s.look(videos, now: at(10)) == .nudge(level: 1))
    s.said(.nudge(level: 1), now: at(10))
    #expect(s.look(work, now: at(15)) == nil)
    #expect(s.look(videos, now: at(20)) == nil)
    #expect(s.look(videos, now: at(45)) == nil)
    #expect(s.look(videos, now: at(70)) == .nudge(level: 2))
    s.said(.nudge(level: 2), now: at(70))
    #expect(s.drifts == 2)
}

@Test func pastTheEndThereIsOnlyTheEnd() {
    var s = FocusSession(minutes: 1, list: ["videos"], now: t0)
    _ = s.look(videos, now: at(0))
    // The Mac slept for an hour.
    #expect(s.look(videos, now: at(3600)) == .ended(drifts: 0))
    #expect(s.look(nil, now: at(3605)) == .ended(drifts: 0))
}

@Test func whatCountsAsADistraction() {
    func hit(_ f: FocusFront, _ e: String) -> Bool { FocusSession.matches(e, f) }
    #expect(hit(videos, "Videos") && hit(videos, "videos.example"))
    #expect(!hit(FocusFront(app: "Safari", isBrowser: true, host: "notvideos.example", title: "videos"), "videos"))
    #expect(!hit(FocusFront(app: "Safari", isBrowser: true, host: "docs.example", title: "videos"), "videos"))
    #expect(!hit(FocusFront(app: "Safari", isBrowser: true, host: "docs.example.com"), "com"))
    #expect(hit(FocusFront(app: "Chat App"), "chat app"))
    #expect(hit(FocusFront(app: "Google Chrome", isBrowser: true, title: "Home - Videos - Google Chrome"), "videos"))
    #expect(!hit(FocusFront(app: "Google Chrome", isBrowser: true, title: "Videography notes"), "video"))
    // A title counts only in a browser.
    #expect(!hit(FocusFront(app: "Notes", title: "videos"), "videos"))
}

@Test func aForgivenPageIsQuietUntilLeft() {
    var s = FocusSession(minutes: 25, list: ["videos"], now: t0)
    s.forgive(videos)
    #expect(s.look(videos, now: at(0)) == nil)
    #expect(s.look(videos, now: at(60)) == nil)
    #expect(s.look(work, now: at(65)) == nil)
    #expect(s.look(videos, now: at(70)) == nil)
    #expect(s.look(videos, now: at(80)) == .nudge(level: 1))
    #expect(s.look(nil, now: at(85)) == nil)
}

private func tempFile() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("focus-\(UUID().uuidString).json") }

@Test func focusNeedsAListAndKeepsIt() {
    let f = tempFile()
    var m = FocusMode(file: f)
    #expect(m.handle(.start(minutes: 25), now: t0).contains("add") && !m.active)
    _ = m.handle(.add(["Videos", "videos"]), now: t0)
    #expect(m.list == ["Videos"])
    #expect(FocusMode(file: f).list == ["Videos"])
    #expect(m.handle(.start(minutes: 25), now: t0).contains("25 minutes") && m.active)
    #expect(m.handle(.list, now: t0).contains("Videos"))
    #expect(m.handle(.stop, now: at(5)).contains("off") && !m.active)
    #expect(m.handle(.stop, now: at(6)).contains("isn't on"))
    #expect(m.handle(.remove("videos"), now: t0).contains("Removed"))
    #expect(FocusMode(file: f).list.isEmpty)
}

@Test func theEndIsSaidOnceAndLinesStayShort() {
    let f = tempFile()
    var m = FocusMode(file: f)
    _ = m.handle(.add(["videos"]), now: t0); _ = m.handle(.start(minutes: 1), now: t0)
    let e = m.look(work, now: at(61))
    #expect(e == .ended(drifts: 0) && m.active)
    m.said(.ended(drifts: 0), now: at(61))
    #expect(!m.active && m.look(videos, now: at(70)) == nil)
    for event in (1...9).map({ FocusEvent.nudge(level: $0) }) + [.ended(drifts: 0), .ended(drifts: 1), .ended(drifts: 3), .ended(drifts: 999)] {
        let line = FocusMode.line(event)
        #expect(line.count < 60 && !line.lowercased().contains("almost human"), "\(line)")
    }
}

@Test func aBrokenListFileIsLeftAloneUntilAChange() throws {
    let f = tempFile()
    try Data("not json".utf8).write(to: f)
    var m = FocusMode(file: f)
    #expect(m.list.isEmpty)
    #expect(try String(contentsOf: f, encoding: .utf8) == "not json")
    _ = m.handle(.add(["videos"]), now: t0)
    #expect(FocusMode(file: f).list == ["videos"])
    #expect(try String(contentsOf: f.appendingPathExtension("broken"), encoding: .utf8) == "not json")
}

@Test func anAddressBarGivesOnlyAHost() {
    #expect(FocusFront.host(addressBar: "videos.example/watch?v=1") == "videos.example")
    #expect(FocusFront.host(addressBar: "https://www.videos.example/a") == "www.videos.example")
    for typed in ["how to cook rice", "videos", "", "videos .example"] { #expect(FocusFront.host(addressBar: typed) == nil, "\(typed)") }
}

@Test func sheGetsStricterEachTime() {
    let lines = (1...5).map { FocusMode.line(.nudge(level: $0)) }
    #expect(lines.first == "Stop right there, sir. Back to work. Now.")
    #expect(Set(lines).count == 5)
    // Past the last step she stays there.
    #expect(FocusMode.line(.nudge(level: 12)) == lines.last)
    #expect(FocusMode.line(.ended(drifts: 0)) == "Time's up, sir. Not one slip. Outstanding.")
    #expect(FocusMode.line(.ended(drifts: 2)) == "Time's up, sir. 2 slips. Do better.")
    #expect(FocusMode.line(.ended(drifts: 3)) == "Time's up, sir. 3 slips. That is unacceptable.")
}

@Test func aNewFocusStartsGentleAgain() {
    var m = FocusMode(file: tempFile())
    _ = m.handle(.add(["videos"]), now: t0); _ = m.handle(.start(minutes: 25), now: t0)
    _ = m.look(videos, now: at(0)); m.said(.nudge(level: 1), now: at(10))
    #expect(m.handle(.stop, now: at(20)) == "Focus is off, sir. One slip. Do better.")
    _ = m.handle(.start(minutes: 25), now: at(30))
    _ = m.look(videos, now: at(30))
    #expect(m.look(videos, now: at(40)) == .nudge(level: 1))
}

@Test func otherWaysOfAddingADistraction() {
    #expect(FocusRequest.read("So add videos as my distraction.") == .add(["videos"]))
    #expect(FocusRequest.read("add videos as a distraction") == .add(["videos"]))
    #expect(FocusRequest.read("add videos and games as distractions") == .add(["videos", "games"]))
    #expect(FocusRequest.read("then what is on my distraction list") == .list)
    #expect(FocusRequest.read("add videos as my distraction in distraction list") == .add(["videos"]))
    #expect(FocusRequest.read("add videos in my distraction list") == .add(["videos"]))
    #expect(FocusRequest.read("add videos into the distractions list.") == .add(["videos"]))
    #expect(FocusRequest.read("add a section on distractions") == nil)
    #expect(FocusRequest.read("add videos as a note about distractions") == nil)
    #expect(FocusRequest.read("add a note that videos are a distraction") == nil)
}
