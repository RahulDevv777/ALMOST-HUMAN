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

// Owner, 2026-12-15: a plain question opened the board. Words only, unless they ask to see it.
@Test(arguments: ["What do you mean by inflation?", "Explain how a bus works", "How does the heart pump blood?", "Teach me Python basics",
                  "Show me how to turn on dark mode", "Why is the sky blue?", "next",
                  "Who is on the board of Apple?", "What's the boarding time?"])
func plainQuestionsAreNotDrawn(_ s: String) { #expect(!DrawAsk.allowed(s, drewBefore: false)) }

@Test(arguments: ["Draw how a bus works", "Can you sketch the water cycle?", "Show me a diagram of the heart", "Explain it on the board",
                  "Give me a picture of how rain forms", "Explain it visually", "make a flowchart of my morning",
                  // 2026-12-16: every way of asking for the board, not only "on the board".
                  "Explain how rain forms on board", "Use the board to explain photosynthesis", "explain it with your board",
                  "show it on a whiteboard", "teach me fractions using the board", "board it"])
func askingToSeeItDraws(_ s: String) { #expect(DrawAsk.allowed(s, drewBefore: false)) }

@Test func carryingOnADrawnLessonKeepsDrawingButANewQuestionDoesNot() {
    #expect(DrawAsk.allowed("Next.", drewBefore: true))
    #expect(DrawAsk.allowed("okay go on", drewBefore: true))
    #expect(!DrawAsk.allowed("what is a mortgage", drewBefore: true))
}

@Test func theBoardStaysShutWhenTheyDidNotAskForADrawing() async throws {
    let board = CountingBoard()
    let tool = DrawTool.make(board, asked: { false })
    let r = try await tool.run(try JSONValue(parsing: #"{"kind":"scene","title":"A bus","parts":[{"label":"Engine","say":"The engine turns the wheels.","prop":"car"}]}"#), ToolContext(turn: 1, callID: "c"))
    #expect(r.status == .failed && r.text.contains("didn't ask for a drawing"))
    #expect(await board.shown == 0)
    let close = try await tool.run(try JSONValue(parsing: #"{"close":true}"#), ToolContext(turn: 1, callID: "c"))
    #expect(close.status == .ok)
}

@Test func theRuleSaysWordsFirstAndPicturesNotBoxes() {
    let rule = DrawTool.rule("Sam")
    #expect(rule.contains("Explain in words") && rule.contains("Don't draw unless Sam asks"))
    #expect(rule.contains("little pictures"))
}

// Owner, 2026-12-15: drawings were "boxes, boxes". Steps, loops and trees are little pictures with words now.
@Test func stepsLoopsAndTreesArePicturesNotBoxes() throws {
    for json in [#"{"kind":"flow","title":"A bus","parts":[{"label":"Diesel tank","say":"a"},{"label":"Engine","say":"b"},{"label":"Wheels turn","say":"c"}]}"#,
                 #"{"kind":"cycle","title":"Water","parts":[{"label":"Sun heats the sea","say":"a"},{"label":"Clouds form","say":"b"},{"label":"Rain falls","say":"c"}]}"#,
                 #"{"kind":"tree","title":"PC","parts":[{"label":"Computer","say":"a"},{"label":"Screen","say":"b","parent":0}]}"#] {
        let plan = SketchLayout.plan(try SketchReader.read(try JSONValue(parsing: json).objectValue ?? [:]))
        #expect(!plan.marks.contains { if case .box = $0.shape { return true }; return false })
        #expect(plan.marks.contains { if case .prop = $0.shape { return true }; return false })
    }
}

@Test func aPartsPictureComesFromItsOwnWords() {
    func pic(_ l: String, _ d: String = "") -> String? { Sketch.picture(for: Sketch.Part(label: l, say: "", detail: d)) }
    #expect(pic("Diesel tank") == "fuel")
    #expect(pic("Engine", "burns fuel") == "gear")
    #expect(pic("Sun heats the sea") == "sun")
    #expect(pic("Clouds form") == "cloud")
    #expect(pic("Your friend") == "person")
    #expect(pic("Xyzzy") == nil)
}

// Hearing test (2026-12-16): wrong words are counted the way a person would, so the numbers can be trusted.
@Test func theHearingTestCountsWrongWords() {
    #expect(HearingScore.errors(said: "Close Safari and open my Downloads folder.", heard: "close safari and open my downloads folder") == 0)
    #expect(HearingScore.errors(said: "Close Safari.", heard: "Glóf safari") == 1)
    #expect(HearingScore.errors(said: "at six in the evening", heard: "at 6 in the evening") == 0)
    #expect(HearingScore.errors(said: "what's on my calendar", heard: "what's on calendar today") == 2)
    var t = HearingScore.Tally(); t.add(said: "one two three four", heard: "one two tree four")
    #expect(t.percent == 25)
}

@Test func theHearingTestPicksTheWayWithFewestWrongWords() {
    let r = [HearingReading(place: "your desk", cleanup: true, said: "close safari", heard: "low safari", heardWithHints: "low safari", loudness: -30),
             HearingReading(place: "your desk", cleanup: false, said: "close safari", heard: "close safari", heardWithHints: "close safari", loudness: -24)]
    #expect(HearingReport.best(r)?.cleanup == false)
    #expect(HearingTest.describe(HearingReport.lines(r)).count == 2)
    // A tie keeps what she has now.
    let tie = [HearingReading(place: "your desk", cleanup: true, said: "a b", heard: "a b", heardWithHints: "a b", loudness: -30),
               HearingReading(place: "your desk", cleanup: false, said: "a b", heard: "a b", heardWithHints: "a b", loudness: -30)]
    for _ in 0..<5 { #expect(HearingReport.best(tie)! == (true, false)) }
    #expect(abs(HearingReport.loudness([Float](repeating: 0.1, count: 3200)) + 20) < 0.01)
}

// The "not for me" marker is never said aloud, even after other words.
@Test func theNotForMeMarkerIsNeverSaid() {
    let said = Box<[String]>([])
    let gate = Overheard { e in if case .text(let t) = e { said.update { $0.append(t) } } }
    gate.pass(.text("Okay. "))
    gate.pass(.text("[not for me]"))
    gate.finish()
    #expect(!said.get().joined().contains("[not for me]"))
}
