import Foundation
import AlmostHumanCore

/// Every tool Almost Human has on a Mac, and how she describes the Mac to the model. Used by the app and by `almost-human-cli run`.
public enum MacTools {
    static let calendar = EventKitStore()
    /// The owner's calendar and Reminders, for what she says aloud when a reminder is due.
    public static var calendarStore: CalendarStore { calendar }
    static let contacts = SystemContacts()

    public static func all(screen: MacScreen) -> [ToolSpec] {
        let home = NSHomeDirectory()
        return FileTools.make(home: home) + ShellTools.make(home: home) + WebTools.make(browserSearch: SafariTab.search)
            + ScreenTools.make(screen: screen, opener: MacOpener())
            + HandsTools.make(driver: MacDriver(), listWindows: { MacDriver.listWindows() })
            + AppleTools.make(calendar: calendar, contacts: contacts) + NotesMail.make() + SendTools.make(contacts: contacts)
            + [Briefing.make(calendar: calendar, pendingNotes: { Notebook(home: home).pending().map(\.text) }), Notebook(home: home).tool(), Lessons(home: home).tool()]
    }

    public static func scheduledMessages(_ store: MemoryStore) -> ToolSpec { ScheduledSend.make(store, contacts: contacts) }

    public static var platform: String {
        "This is a Mac (macOS \(ProcessInfo.processInfo.operatingSystemVersionString)). You can look at the screen, open apps, links, files and folders, read, write, search and bin files, run shell commands, search the web and read pages, use the owner's Calendar, Reminders, Contacts, Notes and Mail, send iMessages, texts and emails (send_message, or scheduled_message for later), and work any app: read its window, click by visible words, fill fields, pick from menus, scroll, press keys and type. When they ask where something is, show it with a ring (point). Draw comparisons, steps, timelines, breakdowns and sums on a card (card). Longer research they want done while they get on with other things goes to a background agent (agent), and so does tidying a folder (agent, organizer) or writing a summary or other document from a folder or file of theirs (agent, maker). Prefer the direct tools (calendar, reminders, notes, send_message, web_search) over clicking through apps."
    }
}
