import Testing
@testable import AlmostHumanMac

@Test func unclearAnswersCountAsNoInsteadOfWaitingForever() async {
    var asked = 0
    let yes = await YesNo.byVoice("Delete it?", ask: { _ in asked += 1; return .nothing }, onOther: { _ in })
    #expect(yes == false)
    #expect(asked == 2)
}

@Test func secondTryAnswerIsUsed() async {
    var answers: [Heard] = [.nothing, .yes]
    let yes = await YesNo.byVoice("Send it?", ask: { _ in answers.removeFirst() }, onOther: { _ in })
    #expect(yes == true)
}

@Test func somethingElseIsANoAndANewCommand() async {
    var asked = 0
    var handed: [String] = []
    let yes = await YesNo.byVoice("Click a spot?", ask: { _ in asked += 1; return .other("open Messages") }, onOther: { handed.append($0) })
    #expect(yes == false && asked == 1 && handed == ["open Messages"])
}
