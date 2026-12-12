import Foundation
import Testing
@testable import AlmostHumanCore

private final class Cards: CardShower, @unchecked Sendable {
    private let lock = NSLock()
    private var _shown: [Card] = []
    var shown: [Card] { lock.withLock { _shown } }
    func show(_ card: Card) async -> Bool { lock.withLock { _shown.append(card) }; return true }
}

private func draw(_ kind: String, _ content: String) async throws -> (ToolResult, [Card]) {
    let cards = Cards()
    let args = JSONValue.object(["kind": .string(kind), "content": .string(content)])
    let r = try await CardTool.make(cards).run(args, ToolContext(turn: 1, callID: "a"))
    return (r, cards.shown)
}

@Test func aTableKeepsItsColumnsAndRows() async throws {
    let (r, c) = try await draw("table", "Phones\nPhone | Price\nA | low\n\n| B | medium |")
    #expect(r.status == .ok)
    #expect(c.first?.title == "Phones" && c.first?.header == ["Phone", "Price"] && c.first?.rows == [["A", "low"], ["B", "medium"]])
}

@Test func barsAreAsLongAsTheirNumbers() async throws {
    let (_, c) = try await draw("bars", "Meetings\nMon | 3\nTue | 0\nWed | 1,200")
    #expect(c.first?.rows == [["Mon", "3"], ["Tue", "0"], ["Wed", "1,200"]])
    #expect(c.first?.lengths == [3.0 / 1200, 0, 1])
}

@Test func allZeroBarsDoNotDivideByZero() async throws {
    let (_, c) = try await draw("bars", "Nothing\nMon | 0\nTue | 0")
    #expect(c.first?.lengths == [0, 0])
}

@Test func aTimelineKeepsTheOrderGiven() async throws {
    let (_, c) = try await draw("timeline", "Today\n13:00 | Lunch\n09:00 | Call")
    #expect(c.first?.rows == [["13:00", "Lunch"], ["09:00", "Call"]])
}

@Test func partsGetSharesAndAnAddedUpTotal() async throws {
    let (_, c) = try await draw("parts", "Budget\nRent | 12,000\nFood | 6000\nOther | 6000")
    #expect(c.first?.rows == [["Rent", "12,000", "50%"], ["Food", "6000", "25%"], ["Other", "6000", "25%"]])
    #expect(c.first?.lengths == [0.5, 0.25, 0.25] && c.first?.footer == "Total 24,000")
    let (r, none) = try await draw("parts", "Empty\nA | 0")
    #expect(r.status == .failed && none.isEmpty)
}

private let goodSums: [(String, String)] = [("2400 * 18 / 100", "432"), ("2,400 × 18%", "432"), ("2400 + 432", "2,832"), ("(1 + 2) * 3 - 4 ÷ 2", "7"),
                  ("-5 + 2", "−3"), ("0.1 + 0.2", "0.3"), ("1 / 3", "0.3333"), ("100 * 110%", "110"), ("1,00,000 − 1", "99,999")]

@Test(arguments: goodSums)
func sumsAreWorkedOutByAssistant(_ sum: String, _ answer: String) async throws {
    let (_, c) = try await draw("maths", "Sum\nTip | \(sum)")
    #expect(c.first?.rows == [["Tip", sum, answer]])
}

@Test(arguments: ["1 / 0", "abc", "2 +", "(2", "2 2", "100 + 10%", "100 - 10%", "100 * (1 + 10%)", "9999999999999999 * 9", "1..2 + 1", "3,14 * 2", "1,23,45 + 1", "",
                  String(repeating: "(", count: 100) + "1" + String(repeating: ")", count: 100), String(repeating: "-", count: 5000) + "1"])
func aSumThatCannotBeTrustedIsRefused(_ sum: String) async throws {
    let (r, c) = try await draw("maths", "Sum\n\(sum)")
    #expect(r.status == .failed && c.isEmpty)
}

private func many(_ line: String, _ n: Int) -> String { String(repeating: line + "\n", count: n) }
private let many61 = String(repeating: "x", count: 61)
private let misfits: [(String, String)] = [("pie", "T\nA | 1"), ("table", ""), ("table", "Title only"), ("table", "T\na|b|c|d|e|f\n1|2|3|4|5|6"),
                  ("table", "T\nA | B\n1"), ("table", "T\nA | B\n" + many("1 | 2", 11)),
                  ("bars", "T\nA | -1"), ("bars", "T\nA | lots"), ("bars", "T\nA | nan"), ("bars", "T\nA | 3,14"), ("bars", "T\nA | inf"),
                  ("bars", "T\n" + many("A | 1", 11)), ("timeline", "T\njust words"),
                  ("timeline", "T\n" + many("1 | x", 13)), ("parts", "T\n" + many("A | 1", 11)),
                  ("maths", "T\n" + many("1+1", 9)), ("table", "T\nA\n" + many61)]

@Test(arguments: misfits)
func whatDoesNotFitDrawsNothing(_ kind: String, _ content: String) async throws {
    let (r, c) = try await draw(kind, content)
    #expect(r.status == .failed && c.isEmpty)
}

@Test func aCardOnlyShowsAndItsContentsNeverReachTheLog() async throws {
    let tool = CardTool.make(Cards())
    let args = try JSONValue(parsing: #"{"kind":"table","content":"Doctor\nWhen\nMonday"}"#)
    #expect(tool.classify(args) == .observe)
    for json in [#"{"kind":"table","content":"Doctor\nWhen\nMonday"}"#, #"{"kind":"table","content":["Doctor","Monday"]}"#,
                 #"{"kind":"table","content":{"title":"Doctor"}}"#] {
        let logged = "\(Redactor.args(try JSONValue(parsing: json)))"
        #expect(!logged.contains("Doctor") && !logged.contains("Monday") && logged.contains("table"))
    }
}

@Test func theReasonForARefusalHoldsNoneOfTheContents() async throws {
    for (kind, content) in [("bars", "Doctor\nMonday | lots"), ("maths", "Doctor\nMonday | 1/0"), ("table", "Doctor\nMonday | b\n1")] {
        let (r, _) = try await draw(kind, content)
        #expect(!r.text.contains("Doctor") && !r.text.contains("Monday"), "\(r.text)")
    }
}

// BUG-57: asked for a comparison table with an app named, she typed it into the app instead.
@Test func theModelIsToldATableGoesOnACardNotIntoAnApp() {
    let said = CardTool.make(Cards()).declaration.description
    #expect(said.contains("table") && said.contains("even if they also ask you to open an app") && said.contains("only when they say to write it in that app"))
}
