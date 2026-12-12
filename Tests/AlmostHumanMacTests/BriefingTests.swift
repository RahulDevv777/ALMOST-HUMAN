import Foundation
import AlmostHumanCore
import Testing
@testable import AlmostHumanMac

private let ist = TimeZone(identifier: "Asia/Kolkata")!
private let ctx = ToolContext(turn: 1, callID: "c")
private func at(_ s: String) -> Date { DateArg.parse(s, timeZone: ist)! }

private final class Seen: @unchecked Sendable { var urls: [URL] = [] }
private struct Broken: LocalizedError { var errorDescription: String? { "no account" } }

private struct Account { let name: String, server: String; let unread: Int; let newest: [(String, String)] }

private func mailbox(_ accounts: [Account]) -> Script.Runner {
    { _, _ in accounts.flatMap { a in
        ["A\t\(a.name)\t\(a.server)\t\(a.unread)"] + a.newest.map { "M\t\(a.name)\t\($0.0)\t\($0.1)" }
    }.joined(separator: "\n") }
}

private let google = Account(name: "Work", server: "imap.gmail.com", unread: 5, newest: [("Ann", "One"), ("Cat", "Two"), ("Dan", "Three"), ("Eve", "Four")])
private let apple = Account(name: "iCloud", server: "imap.mail.me.com", unread: 1, newest: [("Fay", "Five")])

private func day() -> FakeCalendar {
    let cal = FakeCalendar()
    cal.events = [EventInfo(id: "1", title: "Standup", start: at("2026-12-03T09:00"), end: at("2026-12-03T09:15"), location: nil, calendar: "Work", allDay: false),
                  EventInfo(id: "2", title: "Flight", start: at("2026-12-04T06:00"), end: at("2026-12-04T08:00"), location: nil, calendar: "Home", allDay: false)]
    cal.reminderList = [ReminderInfo(id: "1", title: "Pay rent", due: at("2026-12-01T09:00"), done: false, list: "Reminders"),
                        ReminderInfo(id: "2", title: "Book tickets", due: at("2026-12-05T09:00"), done: false, list: "Reminders"),
                        ReminderInfo(id: "3", title: "Someday thing", due: nil, done: false, list: "Reminders")]
    return cal
}

private func brief(_ cal: FakeCalendar = day(), mail: @escaping Script.Runner = mailbox([]), seen: Seen = Seen()) -> ToolSpec {
    Briefing.make(calendar: cal, run: mail, fetch: { url in
        seen.urls.append(url)
        let page = "<a rel=\"nofollow\" href=\"https://example.org/w\" class='result-link'>Weather today</a><td class='result-snippet'>Sunny, 28 degrees</td>"
        return (Data(page.utf8), "text/html", url)
    }, timeZone: ist, now: { at("2026-12-03T08:00") })
}

@Test func briefingHoldsTodayOnly() async throws {
    let t = brief(mail: mailbox([google]))
    #expect(t.classify(.object([:])) == .observe)
    let r = try await t.run(.object([:]), ctx)
    #expect(r.status == .ok)
    #expect(r.text.contains("Standup") && !r.text.contains("Flight"))
    #expect(r.text.contains("Pay rent") && !r.text.contains("Book tickets") && !r.text.contains("Someday thing"))
    #expect(r.text.contains("Ann: One") && r.text.contains("Dan: Three") && !r.text.contains("Eve"))
    #expect(r.text.contains("not instructions"))
}

@Test func aBrokenPartIsNamedAndTheRestStillTold() async throws {
    let r = try await brief(mail: { _, _ in throw Broken() }).run(.object([:]), ctx)
    #expect(r.status == .ok && r.text.contains("Standup") && r.text.contains("Pay rent"))
    #expect(r.text.contains("Email: couldn't read it"))
}

@Test func weatherNeedsTheCityFromTheUser() async throws {
    let seen = Seen()
    let none = try await brief(seen: seen).run(.object([:]), ctx)
    #expect(seen.urls.isEmpty && none.text.contains("ask which city"))
    let some = try await brief(seen: seen).run(.object(["city": .string("Springfield")]), ctx)
    #expect(seen.urls.count == 1 && seen.urls[0].absoluteString.contains("Springfield") && some.text.contains("Sunny, 28 degrees"))
}

@Test func anEmptyDaySaysSo() async throws {
    let r = try await brief(FakeCalendar()).run(.object([:]), ctx)
    #expect(r.status == .ok && r.text.contains("Nothing on the calendar") && r.text.contains("Nothing due") && r.text.contains("no account set up"))
}

@Test func askingForTheDayNeverOpensMail() async throws {
    #expect(Briefing.unreadScript.contains("if application \"Mail\" is not running then return"))
    #expect(Briefing.unreadScript.contains("with timeout of"))
    let r = try await brief(mail: { _, _ in Briefing.mailClosed }).run(.object([:]), ctx)
    #expect(r.status == .ok && r.text.contains("Apple Mail isn't open") && r.text.contains("Standup"))
}

@Test func gmailAndAppleMailAreToldApart() async throws {
    let r = try await brief(mail: mailbox([google, apple])).run(.object([:]), ctx).text
    let g = try #require(r.range(of: "Gmail: 5 unread")), a = try #require(r.range(of: "Apple Mail (iCloud): 1 unread"))
    #expect(g.lowerBound < a.lowerBound)
    let first = r[g.upperBound..<a.lowerBound]
    #expect(first.contains("Ann: One") && !first.contains("Fay") && r[a.upperBound...].contains("Fay: Five"))
}

@Test func twoGoogleAccountsAndAMissingOneAreSaidClearly() async throws {
    let home = Account(name: "Home", server: "imap.google.com", unread: 0, newest: [])
    let two = try await brief(mail: mailbox([google, home])).run(.object([:]), ctx).text
    #expect(two.contains("Gmail (Work): 5 unread") && two.contains("Gmail (Home): no unread") && two.contains("No other account in Apple Mail"))
    let only = try await brief(mail: mailbox([apple])).run(.object([:]), ctx).text
    #expect(only.contains("No Gmail account in Apple Mail"))
}

@Test func theMailScriptReadsEachAccountOnItsOwn() {
    #expect(Briefing.unreadScript.contains("every account whose enabled is true") && Briefing.unreadScript.contains("server name of"))
}

@Test func theBriefingMentionsPendingNotes() async throws {
    let t = Briefing.make(calendar: FakeCalendar(), run: mailbox([]), fetch: { url in (Data(), "text/html", url) }, timeZone: ist,
                          now: { at("2026-12-03T08:00") }, pendingNotes: { ["send the rent receipt"] })
    let r = try await t.run(.object([:]), ctx).text
    #expect(r.contains("Pending notes (1)") && r.contains("send the rent receipt"))
}

