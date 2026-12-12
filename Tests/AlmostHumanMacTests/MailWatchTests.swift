import Foundation
import Testing
@testable import AlmostHumanMac

@Test func mailLinesBecomeMessagesWithTheirTimes() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let out = "41\tPriya Shah <priya@example.com>\tYour visa\t90\n42\tOmar <o@x.org>\tLunch\t7200\nbroken line\n"
    let m = MailWatch.parse(out, now: now)
    #expect(m.count == 2)
    #expect(m[0] == MailWatch.Message(id: "41", sender: "Priya Shah <priya@example.com>", subject: "Your visa", received: now.addingTimeInterval(-90)))
}

@Test func theGistIsTwoSentences() {
    #expect(MailWatch.gist("Hi. Your slot is booked. Bring your passport. Thanks.") == "Hi. Your slot is booked.")
}

@Test(arguments: [("keep an eye on my mail and call me when Priya writes", true), ("watch the visa page and call me once a date opens", true),
                  ("keep checking the price and ring me when it drops", true), ("research MacBooks and call me when the report is ready", false)])
func aWatchRequestIsNotACallAfterAnAgent(_ words: String, _ watch: Bool) {
    #expect(PhoneTool.isWatchRequest(words) == watch)
    #expect(PhoneTool.asksForCallAfter(words))
}

@Test func aMailAlreadySeenIsNotNewAgainWhenItsTimeDrifts() {
    let seen = Date(timeIntervalSince1970: 1_800_000_000)
    let old = MailWatch.Message(id: "1", sender: "a", subject: "", received: seen.addingTimeInterval(1))
    let new = MailWatch.Message(id: "2", sender: "a", subject: "", received: seen.addingTimeInterval(60))
    #expect(MailWatch.fresh([new, old], since: seen) == [new])
}

@Test func aMailIsReadInShortCleanPiecesNeverCutMidWord() {
    let body = """
    Hi Sam,

    Your visa appointment is confirmed for 3 March at 10:30. Please bring your passport, the DS-160 confirmation page and one photo. Details are at https://example.org/visa?id=123&x=y and questions go to help@example.org.

    Thanks,
    The Visa Team

    On Mon, 2 Mar 2026, someone <a@b.c> wrote:
    > old quoted text that must not be read
    """
    let pieces = MailWatch.forReading(body)
    let all = pieces.joined(separator: " ")
    #expect(all.contains("Your visa appointment is confirmed for 3 March at 10:30."))
    #expect(all.contains("The Visa Team"))
    #expect(!all.contains("http") && !all.contains("@") && !all.contains("old quoted"))
    #expect(pieces.allSatisfy { $0.count <= 200 })
    #expect(pieces.allSatisfy { $0.last.map { ".!?,".contains($0) || $0.isLetter || $0.isNumber } ?? false })
}

@Test func aLongMailStopsAtAWholeSentenceAndSaysSo() {
    let body = Array(repeating: "This sentence is part of a very long email about nothing much at all.", count: 60).joined(separator: " ")
    let pieces = MailWatch.forReading(body)
    #expect(pieces.joined(separator: " ").count < 1700)
    #expect(pieces.last == "That's the start of it. The rest is in your mail.")
}

@Test func aVeryLongSentenceIsSplitBetweenWords() {
    let body = Array(repeating: "word", count: 120).joined(separator: " ")
    let pieces = MailWatch.forReading(body)
    #expect(pieces.count > 1 && pieces.allSatisfy { $0.count <= 200 && !$0.hasPrefix("ord") })
}
