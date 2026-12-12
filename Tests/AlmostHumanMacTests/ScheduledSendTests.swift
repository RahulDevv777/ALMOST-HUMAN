import Foundation
import AlmostHumanCore
import Testing
@testable import AlmostHumanMac

private struct Book: ContactBook { func find(_ name: String) async throws -> [ContactInfo] { name.lowercased() == "alex" ? [ContactInfo(name: "Alex", phones: ["98765 01234"], emails: [])] : [] } }
private func store() throws -> MemoryStore {
    try MemoryStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("almost-human-send-\(UUID().uuidString)/memory.sqlite"))
}
private func args(_ s: String) -> JSONValue { try! JSONValue(parsing: s) }
private let add = #"{"action":"add","recipient":"+919876501234","recipient_name":"Alex","channel":"whatsapp","text":"hi","time":"18:00","days":"daily"}"#

@Test func settingUpAsksWithTheExactPersonWordsAndTime() async throws {
    let t = ScheduledSend.make(try store(), contacts: Book(), region: "IN")
    guard case .outward(.scheduledSend, let q) = t.classify(args(add)) else { Issue.record("did not ask"); return }
    #expect(q.contains("Alex") && q.contains("+919876501234") && q.contains("\"hi\"") && q.contains("every day") && q.contains("6:00 PM") && q.contains("WhatsApp"))
}

@Test func aNameIsLookedUpFirstAndNothingIsSaved() async throws {
    let m = try store(), t = ScheduledSend.make(m, contacts: Book(), region: "IN")
    let a = args(#"{"action":"add","recipient":"Alex","channel":"whatsapp","text":"hi","time":"18:00","days":"daily"}"#)
    #expect(t.classify(a) == .act)
    await m.heard("every day at six send Alex hi", turn: 1)
    let r = try await t.run(a, ToolContext(turn: 1, callID: "c"))
    #expect(r.text.contains("+919876501234") && r.text.contains("Not scheduled yet"))
    #expect(try await m.outgoing().isEmpty)
}

@Test func theNameMustOwnTheNumber() async throws {
    let m = try store(), t = ScheduledSend.make(m, contacts: Book(), region: "IN")
    await m.heard("every day at six send Alex hi", turn: 1)
    let r = try await t.run(args(add.replacingOccurrences(of: "+919876501234", with: "+911111111111")), ToolContext(turn: 1, callID: "c"))
    #expect(r.status == .failed && r.only?.contains("send_message") == false)
    #expect(try await m.outgoing().isEmpty)
    #expect(try await t.run(args(add), ToolContext(turn: 1, callID: "d")).status == .ok)
    #expect(try await m.outgoing().count == 1)
}

private final class Sent: @unchecked Sendable { var calls: [JSONValue] = [] }
private func sender(_ sent: Sent, _ result: ToolResult = .ok("Sent.")) -> ToolSpec {
    ToolSpec(declaration: ToolDeclaration(name: "send_message", description: "s", parameters: .object([:])), classify: { _ in .act },
             run: { a, _ in sent.calls.append(a); return result })
}
private let message = Outgoing(id: 1, channel: "whatsapp", name: "Alex", handle: "+919876501234", subject: "", text: "hi", time: "18:00", days: "daily", next: Date())

@Test func exactlyWhatWasApprovedIsSentOnce() async {
    let sent = Sent()
    let d = await ScheduledSend.deliver(message, late: false, send: sender(sent), screen: { nil })
    #expect(d.sent && sent.calls.count == 1 && sent.calls[0]["to"]?.stringValue == "+919876501234" && sent.calls[0]["text"]?.stringValue == "hi")
    #expect(d.say.contains("Alex"))
}

@Test(arguments: [(true, nil as String?), (false, "the screen was locked")])
func lateOrBusyIsNotSent(_ late: Bool, _ busy: String?) async {
    let sent = Sent()
    let d = await ScheduledSend.deliver(message, late: late, send: sender(sent), screen: { busy })
    #expect(!d.sent && sent.calls.isEmpty && d.say.contains("didn't send"))
}

@Test func aFailedSendIsSaidNotRepeated() async {
    let sent = Sent()
    let d = await ScheduledSend.deliver(message, late: false, send: sender(sent, .failed("WhatsApp didn't open.")), screen: { nil })
    #expect(!d.sent && sent.calls.count == 1 && d.say.contains("WhatsApp didn't open"))
}

private struct EmptyBook: ContactBook { func find(_ name: String) async throws -> [ContactInfo] { [] } }

// The person isn't in Contacts: the number comes in the next request, and one yes must be enough.
@Test func aNumberTheOwnerSaysIsAcceptedForSomeoneNotInContacts() async throws {
    let m = try store(), t = ScheduledSend.make(m, contacts: EmptyBook(), region: "IN")
    await m.heard("every day at six send my mom a message saying hi", turn: 1)
    await m.heard("98765 01234", turn: 2)
    let a = args(add.replacingOccurrences(of: "Alex", with: "Mom"))
    #expect(try await t.run(a, ToolContext(turn: 2, callID: "c")).status == .ok)
    #expect(try await m.outgoing().count == 1)
    // A number nobody said, under a name nobody has saved, is refused.
    let other = args(add.replacingOccurrences(of: "Alex", with: "Mom").replacingOccurrences(of: "+919876501234", with: "+911111111111"))
    #expect(try await t.run(other, ToolContext(turn: 2, callID: "d")).status == .failed)
}

@Test func aSavedNameWithSomeoneElsesNumberIsRefusedEvenIfSaid() async throws {
    let m = try store(), t = ScheduledSend.make(m, contacts: Book(), region: "IN")
    await m.heard("every day at six send Alex hi on 91111 11111", turn: 1)
    #expect(try await t.run(args(add.replacingOccurrences(of: "+919876501234", with: "+919111111111")), ToolContext(turn: 1, callID: "c")).status == .failed)
}

@Test func sendingAtOnceSaysRightNow() async {
    let send = SendTools.make(contacts: Book())[0]
    #expect(send.sends(args(#"{"to":"Alex","text":"hi","channel":"whatsapp"}"#))?.contains("right now") == true)
}

@Test func everythingIsCheckedBeforeTheQuestion() async throws {
    let m = try store(), t = ScheduledSend.make(m, contacts: Book(), region: "IN"), context = ToolContext(turn: 1, callID: "c")
    await m.heard("every day at six send Alex a greeting", turn: 1)
    #expect(await t.precheck(args(add), context)?.status == .failed)   // "hi" was never said
    await m.heard("every day at six send Alex hi", turn: 2)
    #expect(await t.precheck(args(add), ToolContext(turn: 2, callID: "d")) == nil)
    #expect(try await m.outgoing().isEmpty)
    #expect(await t.precheck(args(add.replacingOccurrences(of: "+919876501234", with: "+911111111111")), ToolContext(turn: 2, callID: "e"))?.status == .failed)
    for _ in 0..<5 { _ = try await t.run(args(add), ToolContext(turn: 2, callID: "f")) }
    #expect(await t.precheck(args(add), ToolContext(turn: 2, callID: "g"))?.status == .failed)   // five already
}

@Test func theQuestionIsShortAndAloudSaysTheNumberDigitByDigit() throws {
    let t = ScheduledSend.make(try store(), contacts: Book(), region: "IN")
    guard case .outward(_, let q) = t.classify(args(add)) else { Issue.record("did not ask"); return }
    #expect(ScheduledSend.isQuestion(q) && q.hasSuffix("Yes or no?") && !q.contains("without asking again"))
    let aloud = ScheduledSend.aloud(q)
    #expect(aloud.contains("Alex, number plus 9 1, 9 8 7 6 5, 0 1 2 3 4") && !aloud.contains("98765") && aloud.contains("\"hi\""))
    guard case .outward(_, let own) = t.classify(args(add.replacingOccurrences(of: #","recipient_name":"Alex""#, with: ""))) else { Issue.record("did not ask"); return }
    #expect(ScheduledSend.aloud(own).contains("to the number plus 9 1, 9 8 7 6 5, 0 1 2 3 4"))
}

@MainActor @Test(arguments: [([Bool?.none, true], true, 2), ([nil, nil], false, 2), ([false], false, 1), ([true], true, 1)])
func anUnheardAnswerIsAskedOnceMoreThenDropped(_ answers: [Bool?], _ want: Bool, _ times: Int) async {
    var left = answers, asked = 0
    let got = await ScheduledSend.answer("Schedule this message. Yes or no?", wait: .milliseconds(50)) { _ in asked += 1; return left.removeFirst() }
    #expect(got == want && asked == times)
}

// A bare number the model picked up from a file or page must not even be asked about.
@Test func aNumberWithoutANameMustHaveBeenSaid() async throws {
    let m = try store(), t = ScheduledSend.make(m, contacts: EmptyBook(), region: "IN")
    let bare = args(add.replacingOccurrences(of: #","recipient_name":"Alex""#, with: ""))
    await m.heard("every day at six send hi", turn: 1)
    #expect(await t.precheck(bare, ToolContext(turn: 1, callID: "c"))?.status == .failed)
    await m.heard("to 98765 01234", turn: 2)
    #expect(await t.precheck(bare, ToolContext(turn: 2, callID: "d")) == nil)
}

private struct LooseBook: ContactBook { func find(_ name: String) async throws -> [ContactInfo] { [ContactInfo(name: "Meera", phones: ["90000 00000"], emails: [])] } }

// Contacts also returns near matches ("me" finds Meera): only that exact name counts as saved.
@Test func aNearMatchInContactsDoesNotBlockASaidNumber() async throws {
    let m = try store(), t = ScheduledSend.make(m, contacts: LooseBook(), region: "IN")
    await m.heard("every day at six send me hi on 98765 01234", turn: 1)
    #expect(await t.precheck(args(add.replacingOccurrences(of: "Alex", with: "Me")), ToolContext(turn: 1, callID: "c")) == nil)
}

// Owner: not having to leave the Mac alone while waiting. A five-second pause is enough.
@Test(arguments: [(false, 2.0, false), (false, 4.9, false), (false, 6.0, true), (true, 600.0, false)])
func aShortPauseIsEnoughButNotALockedScreen(_ locked: Bool, _ idle: Double, _ free: Bool) {
    #expect((ScheduledSend.busy(locked: locked, idle: idle) == nil) == free)
}

@Test func onlyAWhatsAppStillInTimeWaitsForThePause() {
    let text = Outgoing(id: 2, channel: "imessage", name: "Alex", handle: "+919876501234", subject: "", text: "hi", time: "18:00", days: "daily", next: Date())
    #expect(!ScheduledSend.ready(message, late: false, screen: { "busy" }))
    #expect(ScheduledSend.ready(message, late: false, screen: { nil }))
    #expect(ScheduledSend.ready(message, late: true, screen: { "busy" }))   // so it is given up on and said
    #expect(ScheduledSend.ready(text, late: false, screen: { "busy" }))
}

// If a key stops the send just after the warning, she must not repeat it at every pause.
@Test func theWarningIsNotRepeatedWithinAMinute() {
    let t = Date(timeIntervalSince1970: 1000)
    #expect(ScheduledSend.warning(lastSaid: nil, now: t) == ScheduledSend.heads)
    #expect(ScheduledSend.warning(lastSaid: t, now: t.addingTimeInterval(59)) == nil)
    #expect(ScheduledSend.warning(lastSaid: t, now: t.addingTimeInterval(61)) == "Sending now.")
}

@Test func aWhatsAppThatNeverGotAPauseSaysSo() async {
    let d = await ScheduledSend.deliver(message, late: true, send: sender(Sent()), screen: { nil })
    #expect(!d.sent && d.say.contains("free moment"))
}
