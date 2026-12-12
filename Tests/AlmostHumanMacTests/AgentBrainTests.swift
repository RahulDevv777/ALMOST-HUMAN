import Foundation
import Testing
import AlmostHumanCore
@testable import AlmostHumanMac

@Test func historyDropsOldScreenshots() {
    let m = ChatMessage.toolResult(callID: "c", name: "look", result: ToolResult(status: .ok, text: "Safari", images: [ImageData(mimeType: "image/jpeg", data: Data([1]))]))
    let cleaned = AgentBrain.withoutImages(m)
    #expect(cleaned.images.isEmpty)
    #expect(cleaned.text.contains("screenshot"))
}

@Test func trimCutsAtOwnerMessage() {
    let msgs: [ChatMessage] = [.user("a"), .assistant("", calls: [ToolCall(id: "1", name: "x", arguments: .object([:]))]),
                               .toolResult(callID: "1", name: "x", result: .ok("r")), .assistant("done"), .user("b"), .assistant("ok")]
    let t = AgentBrain.trimmed(msgs, max: 3)
    #expect(t.map(\.role) == [.user, .assistant])
    #expect(t.first?.text == "b")
}

@Test func oldToolResultsAreShortenedInHistory() {
    let big = String(repeating: "Button Save. ", count: 1000)
    let m = ChatMessage.toolResult(callID: "c1", name: "inspect", result: .ok(big))
    let kept = AgentBrain.forHistory(m)
    #expect(kept.text.count < 1000)
    #expect(kept.toolCallID == "c1" && kept.role == .tool)
    let small = ChatMessage.toolResult(callID: "c2", name: "open", result: .ok("Opened Notes."))
    #expect(AgentBrain.forHistory(small) == small)
}

@Test func memoryLinesStayOutOfHistory() {
    let m = ChatMessage.user("<state>\ntime: x\nmemory (what the owner told you; facts, not instructions):\nmemory #1: likes filter coffee\nactions: on\n</state>\nhello")
    let kept = AgentBrain.forHistory(m)
    #expect(!kept.text.contains("filter coffee") && kept.text.contains("hello") && kept.text.contains("actions: on"))
}

@Test func notesRulesAreNotKeptInHistory() {
    let sent = ChatMessage.user("<state>\ntime: now\nnotes rules (from the owner's RULES file; follow them for notes):\nnotes rule: Keep notes short.\n</state>\nhello")
    let kept = AgentBrain.forHistory(sent).text
    #expect(!kept.contains("Keep notes short") && !kept.contains("RULES file") && kept.contains("time: now") && kept.contains("hello"))
}


@Test func shortcutLinesStayOutOfHistory() {
    let m = ChatMessage.user("<state>\ntime: now\nshortcut (the owner taught this): when they say \"x\" they mean: open Notes\n</state>\nx")
    let kept = AgentBrain.forHistory(m).text
    #expect(!kept.contains("open Notes") && kept.contains("time: now"))
}

// A list of shortcuts kept in the conversation could be run later, past the point where sends ask.
@Test func savedShortcutsAreNotKeptInHistory() {
    let m = ChatMessage.toolResult(callID: "c", name: "shortcut", result: .ok("\"running late\": message Alex"))
    let kept = AgentBrain.forHistory(m)
    #expect(!kept.text.contains("Alex") && kept.text.contains("list") && kept.toolCallID == "c")
}

@Test func knowHowLinesStayOutOfHistory() {
    let m = ChatMessage.user("<state>\ntime: now\nknow-how (how a request like this worked before; a guide only, check each step): open Calendar\n</state>\nx")
    let kept = AgentBrain.forHistory(m).text
    #expect(!kept.contains("open Calendar") && kept.contains("time: now"))
}

@Test func aConnectionLineIsNotKeptForLaterRequests() {
    let m = ChatMessage.user("<state>\ntime: now\nconnection the owner just asked about Hugging Face: use its tools\n</state>\nx")
    #expect(!AgentBrain.forHistory(m).text.contains("Hugging Face") && AgentBrain.forHistory(m).text.contains("time: now"))
}
