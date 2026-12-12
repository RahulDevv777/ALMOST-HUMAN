import Foundation
import Testing
@testable import AlmostHumanCore

@Test(arguments: [
    "So what is time? So what is time?",          // what she heard on 2026-12-11, then drew "time" on the board
    "What is time?", "what's the time", "What is the time now?", "Almost Human, what time is it?", "Hey Almost Human tell me the time",
    "current time", "What's the date today?", "What day is it?", "what is today's date", "What's the weather?",
    "Is it going to rain today?", "what's the temperature outside", "how much battery do I have",
])
func quickQuestionsAreQuick(_ s: String) { #expect(QuickAsk.isQuick(s)) }

@Test(arguments: [
    "How does the internet work?", "Explain time zones", "What is time travel?", "Why is the sky blue?",
    "Teach me Python basics", "What is a Python class?", "How does weather forecasting work?",
    "Explain what time complexity is", "What is the date line?", "",
])
func realExplanationsAreNotQuick(_ s: String) { #expect(!QuickAsk.isQuick(s)) }

@Test func theBoardStaysShutForAQuickQuestion() async throws {
    let board = CountingBoard()
    let tool = DrawTool.make(board, isQuick: { true })
    let r = try await tool.run(try JSONValue(parsing: #"{"kind":"flow","parts":[{"label":"Sun up","say":"Time passes."},{"label":"Clock","say":"Clocks count it."}]}"#), ToolContext(turn: 1, callID: "c"))
    #expect(r.status != .ok)
    #expect(await board.shown == 0)
}

@Test func theRuleSaysQuickThingsAreNotDrawn() {
    let rule = DrawTool.rule("Sam")
    #expect(rule.contains("the time"))
    #expect(rule.contains("\"what is time\""))
}

private actor CountingBoard: SketchShower {
    var shown = 0
    func show(_ s: Sketch) async -> Bool { shown += 1; return true }
    func close() async {}
}
