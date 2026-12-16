import Foundation
import Testing
@testable import AlmostHumanMac

private func at(_ s: String) -> Date {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm"
    return f.date(from: s)!
}

/// "Remind me at 4:15 to drink water": at 4:15 she says it aloud, once (owner, 2026-12-16: it was only added to Reminders).
@Test func aTimedReminderIsSaidWhenDueOnce() {
    let water = ReminderInfo(id: "R1", title: "Drink water", due: at("2026-12-16T16:15"), done: false, list: "Reminders")
    #expect(DueReminders.due([water], now: at("2026-12-16T16:14"), told: []).isEmpty)          // not yet
    let now = DueReminders.due([water], now: at("2026-12-16T16:15").addingTimeInterval(10), told: [])
    #expect(now.count == 1)
    #expect(now[0].line == "It's 4:15. You asked me to remind you: drink water.")
    #expect(DueReminders.due([water], now: at("2026-12-16T16:16"), told: [now[0].key]).isEmpty) // said once
}

@Test func onlyRemindersWithATimeAndNotDoneAreSaid() {
    var dayOnly = ReminderInfo(id: "R2", title: "Pay rent", due: at("2026-12-16T00:00"), done: false, list: "Reminders")
    dayOnly.timed = false
    let done = ReminderInfo(id: "R3", title: "Call Alex", due: at("2026-12-16T16:00"), done: true, list: "Reminders")
    let none = ReminderInfo(id: "R4", title: "Someday", due: nil, done: false, list: "Reminders")
    #expect(DueReminders.due([dayOnly, done, none], now: at("2026-12-16T16:05"), told: []).isEmpty)
}

/// The Mac was asleep or she was busy: up to 15 minutes late it is still said, saying when it was for; later, not.
@Test func aLateReminderSaysWhenItWasFor() {
    let r = ReminderInfo(id: "R5", title: "Stretch", due: at("2026-12-16T18:00"), done: false, list: "Reminders")
    #expect(DueReminders.due([r], now: at("2026-12-16T18:10"), told: []).first?.line == "A reminder from 6 p.m.: stretch.")
    #expect(DueReminders.due([r], now: at("2026-12-16T18:20"), told: []).isEmpty)
}

/// Moved to a later time, it is said again then; old keys are let go after two days.
@Test func aSnoozedReminderComesDueAgain() {
    let first = ReminderInfo(id: "R6", title: "Tea", due: at("2026-12-16T16:00"), done: false, list: "Reminders")
    let key = DueReminders.key("R6", at("2026-12-16T16:00"))
    let later = ReminderInfo(id: "R6", title: "Tea", due: at("2026-12-16T16:30"), done: false, list: "Reminders")
    #expect(DueReminders.due([first], now: at("2026-12-16T16:01"), told: [key]).isEmpty)
    #expect(DueReminders.due([later], now: at("2026-12-16T16:31"), told: [key]).count == 1)
    #expect(DueReminders.pruned([key], now: at("2026-12-19T16:00")).isEmpty)
    #expect(DueReminders.pruned([key], now: at("2026-12-17T16:00")) == [key])
}
