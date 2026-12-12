import Testing
@testable import AlmostHumanCore

@Test(arguments: ["keep going", "yes", "Yeah, keep checking.", "continue", "go on please", "carry on", "sure", "keep looking", "look again"])
func keepWordsKeep(_ s: String) { #expect(WatchAsk.read(s) == .keep) }

@Test(arguments: ["that's enough", "stop", "no", "cancel", "leave it", "that's fine", "no thanks, that's all", "done", "enough"])
func stopWordsStop(_ s: String) { #expect(WatchAsk.read(s) == .stop) }

@Test func theLastWordWins() {
    #expect(WatchAsk.read("no, keep going") == .keep)
    #expect(WatchAsk.read("yes, I mean stop") == .stop)
}

@Test func mumblingIsUnclear() {
    #expect(WatchAsk.read("hmm what was the price") == nil)
    #expect(WatchAsk.read("") == nil)
    #expect(WatchAsk.read("nobody") == nil)
}

@Test func silenceTakesTheDefault() {
    #expect(WatchAsk.default(for: .every) == .keep && WatchAsk.default(for: .new) == .keep)
    #expect(WatchAsk.default(for: .when) == .stop && WatchAsk.default(for: .once) == .stop)
    #expect(WatchAsk.reply(.keep, every: 300) == "Okay, I'll keep checking every 5 minutes.")
    #expect(WatchAsk.reply(.stop, every: 300) == "Okay, I've stopped watching that.")
}

@Test(arguments: ["no need to keep checking", "don't keep checking", "do not keep going", "no more", "stop checking", "stop watching it", "you can stop looking"])
func negationsStop(_ s: String) { #expect(WatchAsk.read(s) == .stop) }

@Test func theQuestionPutsKeepFirstSoYesMeansKeep() {
    #expect(WatchAsk.question.hasPrefix("Should I keep checking"))
    #expect(WatchAsk.read("yes") == .keep)
}

@Test func howOftenIsSaidInPlainWords() {
    #expect(WatchAsk.often(30) == "every 30 seconds")
    #expect(WatchAsk.often(60) == "every minute")
    #expect(WatchAsk.often(300) == "every 5 minutes")
    #expect(WatchAsk.often(3600) == "every hour")
    #expect(WatchAsk.often(7200) == "every 2 hours")
    #expect(WatchAsk.reply(.keep, every: 30) == "Okay, I'll keep checking every 30 seconds.")
}
