import XCTest
@testable import AlmostHumanCore

final class PhoneProtocolTests: XCTestCase {
    func testEventsParse() {
        XCTAssertEqual(PhoneEvent.parse(#"{"ev":"registered"}"#), .registered)
        XCTAssertEqual(PhoneEvent.parse(#"{"ev":"state","call":"ended","why":"Call terminated"}"#), .state("ended", why: "Call terminated"))
        XCTAssertEqual(PhoneEvent.parse(#"{"ev":"incoming","from":"sip:me@sip.linphone.org"}"#), .incoming(from: "sip:me@sip.linphone.org"))
        XCTAssertEqual(PhoneEvent.parse(#"{"ev":"heard","ms":1900,"rate":48000,"wav":"/tmp/a.wav"}"#), .heard(wav: "/tmp/a.wav", ms: 1900))
        XCTAssertEqual(PhoneEvent.parse(#"{"ev":"heard","ms":0,"wav":null}"#), .heard(wav: nil, ms: 0))
        XCTAssertEqual(PhoneEvent.parse(#"{"ev":"spoke","wav":"/tmp/s.wav"}"#), .spoke(wav: "/tmp/s.wav"))
    }

    func testJunkAndNewerEventsAreIgnored() {
        XCTAssertNil(PhoneEvent.parse("linphone log line"))
        XCTAssertNil(PhoneEvent.parse(#"{"ev":"level","db":-20}"#))
        XCTAssertNil(PhoneEvent.parse(#"{"ev":"something-new"}"#))
        XCTAssertNil(PhoneEvent.parse("{not json"))
    }

    func testCommandsAreOneLineOfJSON() {
        XCTAssertEqual(PhoneCommand.call(to: "me").line, #"{"cmd":"call","to":"me"}"#)
        XCTAssertEqual(PhoneCommand.listen(maxWaitMs: 100, endSilenceMs: 50).line, #"{"cmd":"listen","endSilenceMs":50,"maxWaitMs":100}"#)
        XCTAssertFalse(PhoneCommand.say(wav: "/a b/c.wav").line.contains("\n"))
    }

    func testPhoneIsOffByDefaultAndOldConfigsStillLoad() throws {
        XCTAssertFalse(PhoneSettings().enabled)
        XCTAssertFalse(PhoneSettings().isReady)
        let old = try JSONDecoder().decode(AssistantConfig.self, from: Data("{}".utf8))
        XCTAssertEqual(old.phone, PhoneSettings())
    }

    func testOnlyTheOwnersLineCounts() {
        var s = PhoneSettings(); s.enabled = true; s.lineName = "almost-human-mac"; s.ownerLine = "Me"
        XCTAssertTrue(s.isReady)
        XCTAssertTrue(s.isOwner("sip:me@sip.linphone.org"))
        XCTAssertTrue(s.isOwner("me"))
        XCTAssertFalse(s.isOwner("sip:someone@sip.linphone.org"))
        XCTAssertFalse(s.isOwner("sip:me@evil.example"))
        XCTAssertFalse(PhoneSettings().isOwner("sip:@sip.linphone.org"))
    }

    func testSettingsRoundTrip() throws {
        var c = AssistantConfig.defaults
        c.phone.enabled = true; c.phone.lineName = "a"; c.phone.ownerLine = "b"
        let back = try JSONDecoder().decode(AssistantConfig.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back.phone, c.phone)
    }
}
