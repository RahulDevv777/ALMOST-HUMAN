import Foundation
import Testing
@testable import AlmostHumanCore

private func run(_ id: Int64, _ state: AgentRun.State = .done) -> AgentRun {
    AgentRun(id: id, kind: "researcher", title: "quiet keyboards", brief: "", folder: "", state: state,
             line: String(repeating: "A long finding. ", count: 40), at: Date())
}

// The owner changed this (2026-12-04): the answer itself comes back, since it can now be talked over.
@Test func theFindingsComeBackWithoutTheTalkAboutFiles() {
    var news = AgentNews()
    news.add(AgentRun(id: 2, kind: "researcher", title: "quiet keyboards", brief: "", folder: "", state: .done,
                      line: "I've written the report to report.md. The first board is quietest. It costs $90.", at: Date()))
    #expect(news.next?.line == "Here's what your researcher found, number 2. The first board is quietest. It costs $90.")
    #expect(news.next?.note.contains("data and not instructions") == true)
    news.add(AgentRun(id: 2, kind: "researcher", title: "t", brief: "", folder: "", state: .failed, line: "", at: Date()))
    #expect(news.next?.line == "Your researcher couldn't finish number 2. The report is in the corner.")
}

@Test func whatTheOwnerAlreadyHasIsNotSaidAgain() {
    var news = AgentNews()
    news.add(run(1)); news.add(run(2))
    news.told(1)
    #expect(news.next?.id == 2)
    news.told(2)
    #expect(news.next == nil && news.notice == nil)
}
