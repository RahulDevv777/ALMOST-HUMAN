import Contacts
import EventKit
import Foundation
import AlmostHumanCore

public struct EventInfo: Sendable, Equatable {
    public let id: String, title: String, start: Date, end: Date, location: String?, calendar: String, allDay: Bool
    public init(id: String, title: String, start: Date, end: Date, location: String?, calendar: String, allDay: Bool) {
        self.id = id; self.title = title; self.start = start; self.end = end; self.location = location; self.calendar = calendar; self.allDay = allDay
    }
}

public struct NewEvent: Sendable, Equatable {
    public var title: String, start: Date, end: Date, location: String?, notes: String?, allDay: Bool
}

public struct ReminderInfo: Sendable, Equatable {
    public let id: String, title: String, due: Date?, done: Bool, list: String
    public var repeats: Bool = false
    /// Due at a time of day, not just on a day: only these are said aloud when due.
    public var timed: Bool = true
}

public struct ContactInfo: Sendable, Equatable {
    public let name: String, phones: [String], emails: [String]
    public init(name: String, phones: [String], emails: [String]) { self.name = name; self.phones = phones; self.emails = emails }
}

/// Calendar and Reminders. Events are only added and listed. Reminders can also be ticked off, moved to a later
/// time, and deleted after the owner's yes.
public protocol CalendarStore: Sendable {
    func events(from: Date, to: Date) async throws -> [EventInfo]
    func addEvent(_ e: NewEvent) async throws -> String
    func reminders(includeDone: Bool) async throws -> [ReminderInfo]
    func reminderLists() async throws -> [String]
    /// A list that doesn't exist yet is created.
    func addReminder(title: String, due: Date?, notes: String?, list: String?) async throws -> String
    func completeReminder(id: String) async throws
    func moveReminder(id: String, due: Date) async throws
    /// Onto another list (made if new): the reminder itself is kept.
    func moveReminder(id: String, list: String) async throws
    func deleteReminder(id: String) async throws
}

public protocol ContactBook: Sendable {
    func find(_ name: String) async throws -> [ContactInfo]
}

// MARK: real ones

public final class EventKitStore: CalendarStore, @unchecked Sendable {
    private let store = EKEventStore()
    public init() {}

    private func access(_ type: EKEntityType) async throws {
        let ok = type == .event ? try await store.requestFullAccessToEvents() : try await store.requestFullAccessToReminders()
        guard ok else {
            let pane = type == .event ? "Calendars" : "Reminders"
            throw HandsError("\(pane) access is off for Almost Human. Turn it on in System Settings → Privacy & Security → \(pane).")
        }
    }

    public func events(from: Date, to: Date) async throws -> [EventInfo] {
        try await access(.event)
        let p = store.predicateForEvents(withStart: from, end: to, calendars: nil)
        return store.events(matching: p).map {
            EventInfo(id: $0.eventIdentifier ?? "", title: $0.title ?? "(no title)", start: $0.startDate, end: $0.endDate,
                      location: $0.location, calendar: $0.calendar?.title ?? "", allDay: $0.isAllDay)
        }
    }

    public func addEvent(_ e: NewEvent) async throws -> String {
        try await access(.event)
        let ev = EKEvent(eventStore: store)
        ev.title = e.title; ev.startDate = e.start; ev.endDate = e.end; ev.location = e.location; ev.notes = e.notes; ev.isAllDay = e.allDay
        guard let cal = store.defaultCalendarForNewEvents else { throw HandsError("There's no calendar to add events to.") }
        ev.calendar = cal
        try store.save(ev, span: .thisEvent, commit: true)
        return ev.eventIdentifier ?? ""
    }

    public func reminders(includeDone: Bool) async throws -> [ReminderInfo] {
        try await access(.reminder)
        let p = includeDone ? store.predicateForReminders(in: nil) : store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let items: [(String, String, DateComponents?, Bool, String, Bool)] = await withCheckedContinuation { c in
            store.fetchReminders(matching: p) { list in
                c.resume(returning: (list ?? []).map { ($0.calendarItemIdentifier, $0.title ?? "", $0.dueDateComponents, $0.isCompleted, $0.calendar?.title ?? "", $0.hasRecurrenceRules) })
            }
        }
        return items.map { ReminderInfo(id: $0.0, title: $0.1, due: $0.2.flatMap { Calendar.current.date(from: $0) }, done: $0.3, list: $0.4, repeats: $0.5, timed: $0.2?.hour != nil) }
    }

    public func reminderLists() async throws -> [String] {
        try await access(.reminder)
        return store.calendars(for: .reminder).map(\.title)
    }

    public func addReminder(title: String, due: Date?, notes: String?, list: String?) async throws -> String {
        try await access(.reminder)
        let r = EKReminder(eventStore: store)
        r.title = title; r.notes = notes
        r.calendar = try list.map(reminderList) ?? defaultList()
        if let due { setDue(r, due) }
        try store.save(r, commit: true)
        return r.calendarItemIdentifier
    }

    private func defaultList() throws -> EKCalendar {
        guard let cal = store.defaultCalendarForNewReminders() else { throw HandsError("There's no Reminders list to add to.") }
        return cal
    }

    private func reminderList(_ name: String) throws -> EKCalendar {
        if let found = store.calendars(for: .reminder).first(where: { $0.title == name }) { return found }
        // Made where the owner's other reminders live, so it syncs the same way.
        let new = EKCalendar(for: .reminder, eventStore: store)
        new.title = name
        new.source = try defaultList().source
        try store.saveCalendar(new, commit: true)
        return new
    }

    private func setDue(_ r: EKReminder, _ due: Date) {
        // A bare date (midnight) is a due day with no alert; a time gets an alert then.
        let midnight = Calendar.current.startOfDay(for: due) == due
        r.dueDateComponents = Calendar.current.dateComponents(midnight ? [.year, .month, .day] : [.year, .month, .day, .hour, .minute], from: due)
        for alarm in r.alarms ?? [] where alarm.structuredLocation == nil { r.removeAlarm(alarm) }
        if !midnight { r.addAlarm(EKAlarm(absoluteDate: due)) }
    }

    private func reminder(_ id: String) async throws -> EKReminder {
        try await access(.reminder)
        guard let r = store.calendarItem(withIdentifier: id) as? EKReminder else { throw HandsError("I can't find that reminder.") }
        return r
    }

    public func completeReminder(id: String) async throws {
        let r = try await reminder(id)
        r.isCompleted = true
        try store.save(r, commit: true)
    }

    public func moveReminder(id: String, due: Date) async throws {
        let r = try await reminder(id)
        setDue(r, due)
        try store.save(r, commit: true)
    }

    public func moveReminder(id: String, list: String) async throws {
        let r = try await reminder(id)
        r.calendar = try reminderList(list)
        try store.save(r, commit: true)
    }

    public func deleteReminder(id: String) async throws {
        try store.remove(try await reminder(id), commit: true)
    }
}

public final class SystemContacts: ContactBook, @unchecked Sendable {
    private let store = CNContactStore()
    public init() {}

    public func find(_ name: String) async throws -> [ContactInfo] {
        guard try await store.requestAccess(for: .contacts) else {
            throw HandsError("Contacts access is off for Almost Human. Turn it on in System Settings → Privacy & Security → Contacts.")
        }
        let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactNicknameKey, CNContactOrganizationNameKey,
                    CNContactPhoneNumbersKey, CNContactEmailAddressesKey] as [CNKeyDescriptor]
        let found = try store.unifiedContacts(matching: CNContact.predicateForContacts(matchingName: name), keysToFetch: keys)
        return found.map { c in
            let full = [c.givenName, c.familyName].filter { !$0.isEmpty }.joined(separator: " ")
            return ContactInfo(name: full.isEmpty ? (c.nickname.isEmpty ? c.organizationName : c.nickname) : full,
                               phones: c.phoneNumbers.map { $0.value.stringValue }, emails: c.emailAddresses.map { $0.value as String })
        }
    }
}
