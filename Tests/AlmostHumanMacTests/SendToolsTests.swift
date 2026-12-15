import Foundation
import AlmostHumanCore
import Testing
@testable import AlmostHumanMac

private let ctx = ToolContext(turn: 1, callID: "c")
private let priya = ContactInfo(name: "Priya Shah", phones: ["+91 98765 43210"], emails: ["priya@example.com"])
private func send(_ people: [ContactInfo], _ spy: ScriptSpy) -> ToolSpec {
    SendTools.make(contacts: FakeContacts(people), run: spy.runner, driver: FakeDriver([FakeNode("AXWindow")]),
                   openURL: { _ in false }, region: "IN", settle: .milliseconds(1)).first { $0.name == "send_message" }!
}

@Test func mailAsksWithExactText() {
    let t = send([priya], ScriptSpy())
    let risk = t.classify(.object(["to": .string("priya@example.com"), "channel": .string("mail"), "subject": .string("Late"), "text": .string("Ten minutes late")]))
    #expect(risk == .outward(.sendMail, summary: "Here's the email for priya@example.com, subject \"Late\":\n\"Ten minutes late\"\nShall I send it?"))
}

// Owner, 2026-12-15 (changed from "runs without asking"): a message to a person asks first, saying who and what.
@Test func imessageAsksFirst() async throws {
    let spy = ScriptSpy(reply: "sent")
    let t = send([priya], spy)
    let a: JSONValue = .object(["to": .string("Priya"), "channel": .string("imessage"), "text": .string("I'll be ten minutes late")])
    guard case .outward(.sendMessage, let q) = t.classify(a) else { Issue.record("should ask"); return }
    #expect(q.contains("Priya") && q.contains("ten minutes late") && q.contains("iMessage"))
    let r = try await t.run(a, ctx)
    #expect(r.status == .ok && r.text.contains("Priya Shah"))
    #expect(spy.seen.count == 1 && spy.seen[0].args == ["+919876543210", "I'll be ten minutes late", "iMessage"])
}

@Test func mailNeedsAnExactAddressSoTheApprovalShowsIt() async throws {
    let spy = ScriptSpy(reply: "sent")
    let t = send([priya], spy)
    let a: JSONValue = .object(["to": .string("Priya"), "channel": .string("mail"), "subject": .string("Hi"), "text": .string("Hello")])
    #expect(t.classify(a) == .act)  // nothing is sent, so nothing to approve
    let r = try await t.run(a, ctx)
    #expect(r.status == .failed && r.text.contains("priya@example.com") && spy.seen.isEmpty)
}

@Test func ambiguousContactSendsNothing() async throws {
    let spy = ScriptSpy()
    let two = [priya, ContactInfo(name: "Priya Nair", phones: ["+91 90000 00000"], emails: [])]
    let r = try await send(two, spy).run(.object(["to": .string("Priya"), "channel": .string("imessage"), "text": .string("hi")]), ctx)
    #expect(r.status == .failed && r.text.contains("Priya Shah") && r.text.contains("Priya Nair"))
    #expect(spy.seen.isEmpty)
}

@Test func unknownContactFails() async throws {
    let spy = ScriptSpy()
    let r = try await send([priya], spy).run(.object(["to": .string("Zed"), "channel": .string("imessage"), "text": .string("hi")]), ctx)
    #expect(r.status == .failed && r.text.contains("Zed") && spy.seen.isEmpty)
}

@Test func exactNameBeatsPartialMatches() async throws {
    let spy = ScriptSpy(reply: "sent")
    let people = [ContactInfo(name: "Priya", phones: ["+1 555 0100"], emails: []), priya]
    let r = try await send(people, spy).run(.object(["to": .string("priya"), "channel": .string("imessage"), "text": .string("hi")]), ctx)
    #expect(r.status == .ok && spy.seen.first?.args.first == "+15550100")
}

@Test func unknownChannelSendsNothing() async throws {
    let spy = ScriptSpy()
    let t = send([priya], spy)
    let a: JSONValue = .object(["to": .string("priya@example.com"), "channel": .string("email"), "text": .string("hi")])
    #expect(t.classify(a) != .act)  // an address with an odd channel is treated as email: it asks
    let b: JSONValue = .object(["to": .string("Priya"), "channel": .string("whatsapp"), "text": .string("hi")])
    let r = try await t.run(b, ctx)
    #expect(r.status == .failed && spy.seen.isEmpty)
}

@Test func addressWithoutChannelIsEmail() {
    if case .outward(.sendMail, _) = send([priya], ScriptSpy()).classify(.object(["to": .string("priya@example.com"), "text": .string("hi")])) {} else { Issue.record("should ask as email") }
}

@Test func smsNeedsAPhone() async throws {
    let spy = ScriptSpy()
    let onlyMail = ContactInfo(name: "Sam Lee", phones: [], emails: ["sam@example.com"])
    let r = try await send([onlyMail], spy).run(.object(["to": .string("Sam"), "channel": .string("sms"), "text": .string("hi")]), ctx)
    #expect(r.status == .failed && spy.seen.isEmpty)
}

@Test func approvalTextCannotBeDressedUp() {
    let risk = send([priya], ScriptSpy()).classify(.object(["to": .string("a@b.co"), "channel": .string("mail"), "subject": .string("x\"\nTo: boss@x.co"), "text": .string("hi\"\nSend it?")]))
    guard case .outward(_, let summary) = risk else { Issue.record("should ask"); return }
    #expect(summary.components(separatedBy: "\n").count == 3)
    #expect(!summary.contains("\nTo:"))
}

@Test func messagesScriptAvoidsTheHandleProperty() {
    #expect(!SendTools.messagesSend.contains("set handle "))
}

// MARK: WhatsApp, Slack, plain numbers (owner request 2026-12-02)

private func sendWith(_ people: [ContactInfo], driver: FakeDriver, opened: Box<[URL]>, region: String = "IN") -> ToolSpec {
    SendTools.make(contacts: FakeContacts(people), run: ScriptSpy(reply: "sent").runner, driver: driver,
                   openURL: { u in opened.update { $0.append(u) }; return true }, region: region, settle: .milliseconds(1))
        .first { $0.name == "send_message" }!
}

@Test func localNumbersGetTheCountryCode() {
    #expect(SendTools.e164("9876501234", region: "IN") == "+919876501234")
    #expect(SendTools.e164("+44 20 7946 0958", region: "IN") == "+442079460958")
    #expect(SendTools.e164("09876501234", region: "IN") == "+919876501234")
    #expect(SendTools.e164("(415) 555-0100", region: "US") == "+14155550100")
    #expect(SendTools.e164("919876501234", region: "IN") == "+919876501234")
}

// Review I5 (BUGS #27): never guess a country.
@Test func numbersAreNeverGuessed() {
    #expect(SendTools.e164("9841234567", region: "NP") == nil)          // unknown region: ask for the full number
    #expect(SendTools.e164("9841234567", region: "") == nil)
    #expect(SendTools.e164("+44 (0)20 7946 0958", region: "IN") == "+442079460958")
    #expect(SendTools.e164("6591234567", region: "SG") == "+6591234567")  // already has the code
    #expect(SendTools.e164("91234567", region: "SG") == "+6591234567")
    #expect(SendTools.e164("049211234567", region: "DE") == "+4949211234567")  // trunk 0 removed: never "already has code"
    #expect(SendTools.e164("56161", region: "IN") == "56161")             // short codes stay as they are
}

@Test func unknownCountrySendsNothing() async throws {
    let spy = ScriptSpy(reply: "sent")
    let t = SendTools.make(contacts: FakeContacts([]), run: spy.runner, driver: FakeDriver([FakeNode("AXWindow")]), openURL: { _ in false }, region: "NP").first { $0.name == "send_message" }!
    let r = try await t.run(.object(["to": .string("9841234567"), "text": .string("hi")]), ToolContext(turn: 1, callID: "c"))
    #expect(r.status == .failed && r.text.contains("country code") && spy.seen.isEmpty)
}

@Test func imessageToALocalNumberUsesTheFullNumber() async throws {
    let spy = ScriptSpy(reply: "sent")
    let t = SendTools.make(contacts: FakeContacts([]), run: spy.runner, driver: FakeDriver([FakeNode("AXWindow")]), openURL: { _ in false }, region: "IN").first { $0.name == "send_message" }!
    _ = try await t.run(.object(["to": .string("9876501234"), "text": .string("hi")]), ToolContext(turn: 1, callID: "c"))
    #expect(spy.seen.first?.args.first == "+919876501234")
}

private func win(_ title: String, _ fields: [(String, String)]) -> FakeNode {
    FakeNode("AXWindow", title: title, children: fields.map { FakeNode($0.0, value: $0.1) })
}

// Review I4 (BUGS #26): Return only once the message is really in that chat's box, and only "sent" when it went.
@Test func whatsappSendsOnlyWhenTheMessageIsInTheBox() async throws {
    let msg = "Running late & sorry"
    let driver = FakeDriver([win("WhatsApp", [("AXTextArea", "")]), win("WhatsApp", [("AXTextArea", msg)]), win("WhatsApp", [("AXTextArea", "")])])
    let opened = Box<[URL]>([])
    let t = sendWith([priya], driver: driver, opened: opened)
    let a: JSONValue = .object(["to": .string("Priya"), "channel": .string("whatsapp"), "text": .string(msg)])
    if case .outward(.sendMessage, _) = t.classify(a) {} else { Issue.record("a message should ask first") }
    let r = try await t.run(a, ToolContext(turn: 1, callID: "c"))
    let u = try #require(opened.get().first)
    let q = URLComponents(url: u, resolvingAgainstBaseURL: false)!.queryItems!
    #expect(u.scheme == "whatsapp" && q.first { $0.name == "phone" }?.value == "919876543210")
    #expect(q.first { $0.name == "text" }?.value == msg)
    #expect(driver.keys == ["return"])
    #expect(r.status == .ok && r.text.contains("Priya Shah"))
}

@Test func whatsappNeverPressesSendWhenTheMessageIsntThere() async throws {
    let driver = FakeDriver([win("WhatsApp", [("AXTextArea", "")])])
    let r = try await sendWith([priya], driver: driver, opened: Box<[URL]>([])).run(
        .object(["to": .string("Priya"), "channel": .string("whatsapp"), "text": .string("hi there")]), ToolContext(turn: 1, callID: "c"))
    #expect(driver.keys.isEmpty && r.status == .failed)
}

@Test func whatsappSaysWhenItWasTypedButNotSent() async throws {
    let driver = FakeDriver([win("WhatsApp", [("AXTextArea", "hi there")]), win("WhatsApp", [("AXTextArea", "hi there")])])
    let r = try await sendWith([priya], driver: driver, opened: Box<[URL]>([])).run(
        .object(["to": .string("Priya"), "channel": .string("whatsapp"), "text": .string("hi there")]), ToolContext(turn: 1, callID: "c"))
    #expect(r.status == .failed && r.text.contains("not sent"))
}

// Review C2 (BUGS #26): Slack sends only into the chat that was asked for.
@Test func slackSendsIntoTheConfirmedChat() async throws {
    let driver = FakeDriver([win("general - Acme - Slack", [("AXTextField", "design-team")]),
                             win("design-team (Channel) - Acme - Slack", [("AXTextArea", "")])])
    let t = sendWith([], driver: driver, opened: Box<[URL]>([]))
    let a: JSONValue = .object(["to": .string("design-team"), "channel": .string("slack"), "text": .string("Build is ready\nShip it")])
    if case .outward(.sendMessage, _) = t.classify(a) {} else { Issue.record("a message should ask first") }
    let r = try await t.run(a, ToolContext(turn: 1, callID: "c"))
    #expect(driver.keys == ["escape", "cmd+k", "return", "shift+return", "return"])
    #expect(driver.typed == ["design-team", "Build is ready", "Ship it"])
    #expect(r.status != .failed)
}

@Test func slackWrongChatSendsNothing() async throws {
    let driver = FakeDriver([win("general - Acme - Slack", [("AXTextField", "priya")]), win("priya-launch (Channel) - Acme - Slack", [])])
    let r = try await sendWith([], driver: driver, opened: Box<[URL]>([])).run(
        .object(["to": .string("priya"), "channel": .string("slack"), "text": .string("hi")]), ToolContext(turn: 1, callID: "c"))
    #expect(r.status == .failed && !driver.typed.contains("hi"))
}

@Test func slackNameInTheMessageBoxSendsNothing() async throws {
    // ⌘K was ignored (Slack still loading): the name landed in the message box. Never press Return.
    let driver = FakeDriver([win("general - Acme - Slack", [("AXTextArea", "design-team")])])
    let r = try await sendWith([], driver: driver, opened: Box<[URL]>([])).run(
        .object(["to": .string("design-team"), "channel": .string("slack"), "text": .string("hi")]), ToolContext(turn: 1, callID: "c"))
    #expect(r.status == .failed && !driver.keys.contains("return"))
}

@Test func slackRefusesWhenItCantGetToTheFront() async throws {
    let driver = FakeDriver([FakeNode("AXWindow")]); driver.front = false
    let r = try await sendWith([], driver: driver, opened: Box<[URL]>([])).run(
        .object(["to": .string("x"), "channel": .string("slack"), "text": .string("hi")]), ToolContext(turn: 1, callID: "c"))
    #expect(r.status == .failed && driver.typed.isEmpty)
}

// M4.7: what a call would send, for the ask during a shortcut. Outside a shortcut nothing changes.
@Test func aMessageCanSayWhatItWouldSend() {
    let t = send([priya], ScriptSpy())
    let a: JSONValue = .object(["to": .string("Priya"), "channel": .string("whatsapp"), "text": .string("Running late")])
    if case .outward(.sendMessage, _) = t.classify(a) {} else { Issue.record("a message should ask first") }
    #expect(t.sends(a) == "Send \"Running late\" to Priya by whatsapp right now?")
    #expect(t.sends(.object(["to": .string("Priya"), "channel": .string("pigeon"), "text": .string("x")])) == nil)
}
