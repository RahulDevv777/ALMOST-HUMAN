import Foundation
import AlmostHumanCore

/// Reads a page in the owner's own Safari without bringing it forward: one background tab per watch, reused and
/// reloaded each time, never the tab they are looking at. Their sign-ins work because it is their Safari.
/// The address travels as an argument, never inside the script. Reads only: it never clicks or types.
public enum SafariTab {
    static let readScript = """
    on run argv
        set u to item 1 of argv
        set known to item 2 of argv
        if application "Safari" is not running then error "SAFARI-CLOSED"
        tell application "Safari"
            if (count of windows) is 0 then error "SAFARI-NO-WINDOW"
            set t to missing value
            set isFront to false
            repeat with w in windows
                repeat with x in tabs of w
                    set a to ""
                    try
                        set a to URL of x
                    end try
                    if a is not missing value and (a is u or (known is not "" and a is known)) then
                        set t to x
                        if (current tab of w) is x then set isFront to true
                        exit repeat
                    end if
                end repeat
                if t is not missing value then exit repeat
            end repeat
            if t is missing value then
                set w to window 1
                set prev to current tab of w
                set t to make new tab at end of tabs of w with properties {URL:u}
                if (current tab of w) is not prev then set current tab of w to prev
            else if not isFront then
                set URL of t to u
            end if
            set prevText to ""
            set txt to ""
            repeat 30 times
                delay 0.5
                try
                    set txt to text of t
                end try
                if txt is not "" and txt is prevText and (length of txt) > 200 then exit repeat
                set prevText to txt
            end repeat
            set finalURL to ""
            try
                set finalURL to URL of t
            end try
            return finalURL & linefeed & txt
        end tell
    end run
    """

    static let closeScript = """
    on run argv
        set u to item 1 of argv
        set known to item 2 of argv
        if application "Safari" is not running then return "no"
        tell application "Safari"
            repeat with w in windows
                repeat with x in tabs of w
                    set a to ""
                    try
                        set a to URL of x
                    end try
                    if a is not missing value and (a is u or (known is not "" and a is known)) and (current tab of w) is not x then
                        close x
                        return "closed"
                    end if
                end repeat
            end repeat
        end tell
        return "none"
    end run
    """

    public struct Page: Sendable, Equatable { public let url: String; public let text: String }

    /// The script's answer: the address it ended on, then the page's text (cut to `limit` characters).
    static func parse(_ out: String, limit: Int = 6000) -> Page? {
        let parts = out.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else { return nil }
        let text = parts[1].split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n")
        guard !text.isEmpty else { return nil }
        return Page(url: parts[0], text: String(text.prefix(limit)))
    }

    /// Nil when Safari isn't open, isn't allowed, or the page showed nothing.
    public static func read(_ url: String, known: String = "", run: Script.Runner = Script.live) async throws -> Page? {
        parse(try await run(readScript, [url, known]))
    }

    /// A search in a background Safari tab, closed afterwards: the results page's text, or nil.
    public static let search: WebTools.BrowserSearch = { url in
        guard let page = try? await read(url.absoluteString) else { return nil }
        await close(url.absoluteString, known: page.url)
        return page.text
    }

    public static func close(_ url: String, known: String = "", run: Script.Runner = Script.live) async {
        _ = try? await run(closeScript, [url, known])
    }
}
