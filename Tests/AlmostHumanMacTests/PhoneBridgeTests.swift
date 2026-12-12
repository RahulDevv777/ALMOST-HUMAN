import AVFoundation
import XCTest
import AlmostHumanCore
@testable import AlmostHumanMac

/// A pretend phone engine: answers each command the way the real one would.
final class FakeLine: PhoneLine, @unchecked Sendable {
    let events: AsyncStream<PhoneEvent>
    private let cont: AsyncStream<PhoneEvent>.Continuation
    private let lock = NSLock()
    private var log: [PhoneCommand] = []
    private var listens = 0
    var heards: [String?] = []          // what each listen returns, in order
    var cutNext = false                 // the next cuttable sentence is talked over by the owner
    var rings = true                    // does the owner pick up
    var sentCommands: [PhoneCommand] { lock.withLock { log } }

    init() { (events, cont) = AsyncStream.makeStream(of: PhoneEvent.self) }
    func emit(_ e: PhoneEvent) { cont.yield(e) }
    func stop() { cont.finish() }

    func send(_ c: PhoneCommand) {
        lock.withLock { log.append(c) }
        switch c {
        case .start: emit(.registered)
        case .call: emit(.state("ringing", why: "")); if rings { emit(.state("connected", why: "")) } else { emit(.state("ended", why: "No answer")) }
        case .answer: emit(.state("connected", why: ""))
        case .say(let w): emit(.spoke(wav: w))
        case .sayCuttable(let w, _):
            if lock.withLock({ defer { cutNext = false }; return cutNext }) {
                let n = lock.withLock { defer { listens += 1 }; return listens }
                emit(.cutin); emit(.heard(wav: n < heards.count ? heards[n] : nil, ms: 1000))
            } else { emit(.spoke(wav: w)) }
        case .listen:
            let n = lock.withLock { defer { listens += 1 }; return listens }
            emit(.heard(wav: n < heards.count ? heards[n] : nil, ms: 1000))
        case .hangup: emit(.state("ended", why: "Call terminated"))
        case .quit: break
        }
    }
}

final class PhoneBridgeTests: XCTestCase {
    func onSettings(_ owner: String = "me") -> @Sendable () -> PhoneSettings {
        { var s = PhoneSettings(); s.enabled = true; s.lineName = "my-mac"; s.ownerLine = owner; return s }
    }
    let audio = PhoneAudio(samples: { path in [Float(path.last?.wholeNumberValue ?? 0)] }, playable: { data in "say:" + String(decoding: data, as: UTF8.self) }, discard: { _ in })

    func make(_ line: FakeLine, brain: Brain = FakeBrain(events: [.text("It is noon.")]), settings: (@Sendable () -> PhoneSettings)? = nil,
              busy: @escaping @Sendable () -> Bool = { false }, transcribe: (@Sendable ([Float]) async throws -> String)? = nil,
              limits: PhoneBridge.Limits = { var l = PhoneBridge.Limits(); l.settle = 0; return l }()) -> PhoneBridge {
        PhoneBridge(line: line, settings: settings ?? onSettings(), brain: brain,
                    transcribe: transcribe ?? { s in s == [1] ? "what time is it" : "goodbye" },
                    synth: FakeSynth(), audio: audio, busy: busy, limits: limits)
    }

    func until(_ what: String = "", _ cond: @escaping () -> Bool) async {
        for _ in 0..<150 { if cond() { return }; try? await Task.sleep(for: .milliseconds(40)) }
        XCTFail("timed out \(what)")
    }

    /// Waits until the line has signed in.
    func signedIn(_ b: PhoneBridge) async {
        for _ in 0..<150 { if await b.isReady { return }; try? await Task.sleep(for: .milliseconds(20)) }
        XCTFail("never signed in")
    }

    func sayings(_ line: FakeLine) -> [String] { line.sentCommands.compactMap { if case .say(let w) = $0 { return w }; if case .sayCuttable(let w, _) = $0 { return w }; return nil } }
    func hungUp(_ line: FakeLine) -> Bool { line.sentCommands.contains(.hangup) }

    func testCallsTheOwnerTalksAndHangsUp() async {
        let line = FakeLine(); line.heards = ["heard-1", "heard-2"]
        let brain = FakeBrain(events: [.text("It is noon.")])
        let bridge = make(line, brain: brain)
        await bridge.start()
        await signedIn(bridge)
        let placed = await bridge.callOwner(opening: "Hi, it is Almost Human.")
        XCTAssertTrue(placed)
        await until("hang up") { self.hungUp(line) }
        XCTAssertTrue(line.sentCommands.contains(.call(to: "me")))
        XCTAssertEqual(brain.asked, ["what time is it"])
        XCTAssertEqual(sayings(line), ["say:Hi, it is Almost Human.", "say:It is noon.", "say:Okay, bye!"])
        await bridge.stop()
    }

    func testTalkingOverHerStopsHerAndIsHeardWithoutAskingAgain() async {
        let line = FakeLine(); line.heards = ["heard-1", "heard-2"]; line.cutNext = true
        let bridge = make(line)
        await bridge.start()
        await signedIn(bridge)
        _ = await bridge.callOwner(opening: "Hi")
        await until("hang up") { self.hungUp(line) }
        // One listen for the first question; the second was already running when she was cut off.
        let listens = line.sentCommands.filter { if case .listen = $0 { return true }; return false }.count
        XCTAssertEqual(listens, 1)
        XCTAssertEqual(sayings(line), ["say:Hi", "say:It is noon.", "say:Okay, bye!"])
        await bridge.stop()
    }

    func testAMailIsReadInFullAfterTheOpening() async {
        let line = FakeLine(); line.heards = ["heard-1"]
        let bridge = make(line)
        await bridge.start()
        await signedIn(bridge)
        _ = await bridge.callOwner(opening: "New email from Priya.", reading: ["First part.", "Second part."])
        await until("hang up") { self.hungUp(line) }
        XCTAssertEqual(Array(sayings(line).prefix(3)), ["say:New email from Priya.", "say:First part.", "say:Second part."])
        await bridge.stop()
    }

    func testNoiseOrEchoOnTheLineNeverStopsTheReading() async {
        let line = FakeLine(); line.heards = ["heard-1"]; line.cutNext = true
        let bridge = make(line)
        await bridge.start()
        await signedIn(bridge)
        _ = await bridge.callOwner(opening: "New email.", reading: ["First part.", "Second part."])
        await until("hang up") { self.hungUp(line) }
        XCTAssertEqual(Array(sayings(line).prefix(3)), ["say:New email.", "say:First part.", "say:Second part."])
        await bridge.stop()
    }

    func testNobodyAnswersNoTalk() async {
        let line = FakeLine(); line.rings = false
        let bridge = make(line)
        await bridge.start()
        await signedIn(bridge)
        _ = await bridge.callOwner(opening: "Hi")
        await until("hang up") { self.hungUp(line) }
        XCTAssertTrue(sayings(line).isEmpty)
        await bridge.stop()
    }

    // MARK: Watches v2: the call reports back and asks "keep going?"

    final class Outcomes: @unchecked Sendable {
        private let lock = NSLock(); private var all: [CallOutcome] = []
        var list: [CallOutcome] { lock.withLock { all } }
        func add(_ o: CallOutcome) { lock.withLock { all.append(o) } }
    }

    func testAMissedCallIsReported() async {
        let line = FakeLine(); line.rings = false
        let bridge = make(line)
        await bridge.start()
        await signedIn(bridge)
        let got = Outcomes()
        _ = await bridge.callOwner(opening: "Gold moved.", ask: WatchAsk.question, done: { got.add($0) })
        await until("result") { !got.list.isEmpty }
        XCTAssertEqual(got.list, [.missed])
        await bridge.stop()
    }

    func testTheQuestionIsAskedAndAnswered() async {
        let line = FakeLine(); line.heards = ["heard-2", "heard-3"]
        let bridge = make(line, transcribe: { s in s == [2] ? "no, that's enough" : "goodbye" })
        await bridge.start()
        await signedIn(bridge)
        let got = Outcomes()
        _ = await bridge.callOwner(opening: "Gold is up.", ask: WatchAsk.question, done: { got.add($0) })
        await until("hang up") { self.hungUp(line) }
        XCTAssertEqual(got.list, [.pickedUp(.stop)])
        XCTAssertEqual(Array(sayings(line).prefix(3)), ["say:Gold is up.", "say:\(WatchAsk.question)", "say:Okay, I've stopped watching that."])
        await bridge.stop()
    }

    func testSilenceAfterTheQuestionTakesTheDefault() async {
        let line = FakeLine(); line.heards = [nil, nil, nil, nil]
        let bridge = make(line)
        await bridge.start()
        await signedIn(bridge)
        let got = Outcomes()
        _ = await bridge.callOwner(opening: "Gold is up.", ask: WatchAsk.question, defaultAnswer: .keep, every: 300, done: { got.add($0) })
        await until("result") { !got.list.isEmpty }
        XCTAssertEqual(got.list, [.pickedUp(.keep)])
        await until("hang up") { self.hungUp(line) }
        XCTAssertTrue(sayings(line).contains("say:\(WatchAsk.again)"))
        XCTAssertTrue(sayings(line).contains("say:Okay, I'll keep checking every 5 minutes."))
        await bridge.stop()
    }

    func testNoQuestionWhenNoneIsGiven() async {
        let line = FakeLine(); line.heards = ["heard-1", "heard-2"]
        let bridge = make(line)
        await bridge.start()
        await signedIn(bridge)
        let got = Outcomes()
        _ = await bridge.callOwner(opening: "Hi, it is Almost Human.", done: { got.add($0) })
        await until("hang up") { self.hungUp(line) }
        XCTAssertEqual(got.list, [.pickedUp(nil)])
        XCTAssertEqual(sayings(line), ["say:Hi, it is Almost Human.", "say:It is noon.", "say:Okay, bye!"])
        await bridge.stop()
    }

    func testACallOverTheHourlyLimitIsNotPlacedNotMissed() async {
        let line = FakeLine(); line.heards = Array(repeating: "heard-3", count: 40)
        var l = PhoneBridge.Limits(); l.settle = 0; l.maxOutgoingPerHour = 1
        let bridge = make(line, limits: l)
        await bridge.start()
        await signedIn(bridge)
        let got = Outcomes()
        _ = await bridge.callOwner(opening: "First.", done: { got.add($0) })
        _ = await bridge.callOwner(opening: "Second.", done: { got.add($0) })   // queued while the first is on
        await until("two results") { got.list.count == 2 }
        XCTAssertEqual(got.list, [.pickedUp(nil), .notPlaced])
        await bridge.stop()
    }

    func testAMinuteWatchCanCallEveryMinute() { XCTAssertEqual(PhoneBridge.Limits().maxOutgoingPerHour, 60) }

    func testSilenceEndsTheCall() async {
        let line = FakeLine(); line.heards = [nil, nil]
        let bridge = make(line)
        await bridge.start()
        await signedIn(bridge)
        _ = await bridge.callOwner(opening: "Hi")
        await until("hang up") { self.hungUp(line) }
        XCTAssertEqual(sayings(line), ["say:Hi", "say:Are you still there?", "say:I'll let you go. Call me any time. Bye!"])
        await bridge.stop()
    }

    func testOnlyTheOwnerIsAnswered() async {
        let line = FakeLine()
        let bridge = make(line)
        await bridge.start()
        await signedIn(bridge)
        line.emit(.incoming(from: "sip:stranger@sip.linphone.org"))
        await until("declined") { self.hungUp(line) }
        XCTAssertFalse(line.sentCommands.contains(.answer))
        await bridge.stop()
    }

    func testTheOwnerCallingInIsAnswered() async {
        let line = FakeLine(); line.heards = ["heard-1", "heard-2"]
        let brain = FakeBrain(events: [.text("Done.")])
        let bridge = make(line, brain: brain)
        await bridge.start()
        await signedIn(bridge)
        line.emit(.incoming(from: "sip:me@sip.linphone.org"))
        await until("answered") { line.sentCommands.contains(.answer) }
        await until("hang up") { self.hungUp(line) }
        XCTAssertEqual(sayings(line).first, "say:Hi, it's Almost Human. What can I do for you?")
        XCTAssertEqual(brain.asked, ["what time is it"])
        await bridge.stop()
    }

    func testNoAnsweringWhileAMacTurnRuns() async {
        let line = FakeLine()
        let bridge = make(line, busy: { true })
        await bridge.start()
        await signedIn(bridge)
        line.emit(.incoming(from: "sip:me@sip.linphone.org"))
        await until("declined") { self.hungUp(line) }
        XCTAssertFalse(line.sentCommands.contains(.answer))
        await bridge.stop()
    }

    func testOffMeansNothingStarts() async {
        let line = FakeLine()
        let bridge = make(line, settings: { PhoneSettings() })
        await bridge.start()
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(line.sentCommands.isEmpty)
        let placed = await bridge.callOwner(opening: "Hi")
        XCTAssertFalse(placed)
    }

    func testCallsPerHourAreLimited() async {
        let line = FakeLine(); line.rings = false
        var l = PhoneBridge.Limits(); l.settle = 0; l.maxOutgoingPerHour = 1
        let bridge = make(line, limits: l)
        await bridge.start()
        await signedIn(bridge)
        let first = await bridge.callOwner(opening: "Hi")
        XCTAssertTrue(first)
        await until("first call over") { self.hungUp(line) }
        try? await Task.sleep(for: .milliseconds(200))
        let second = await bridge.callOwner(opening: "Hi again")
        XCTAssertFalse(second)
        await bridge.stop()
    }

    final class AskingBrain: Brain, @unchecked Sendable {
        var bridge: PhoneBridge?
        let answers = Box<[Bool?]>([])
        func reply(to text: String, image: ImageData?, onEvent: @escaping @Sendable (TurnEvent) -> Void) async -> TurnOutcome {
            let yes = await bridge?.askYesNo("Send it?")
            answers.update { $0.append(yes) }
            return TurnOutcome(messages: [], finalText: yes == true ? "Sent." : "Okay, not sent.", status: .completed)
        }
    }

    func testYesNoByVoiceOnTheCall() async {
        for (said, expect, reply) in [("yeah", true, "Sent."), ("no", false, "Okay, not sent."), ("banana", false, "Okay, not sent.")] {
            let line = FakeLine(); line.heards = ["h1", "h2", "h3", "h4"]
            let words = Box<[String]>(["send a message", said, said, "goodbye"])
            let brain = AskingBrain()
            let bridge = make(line, brain: brain, transcribe: { _ in
                var w = ""; words.update { if !$0.isEmpty { w = $0.removeFirst() } }; return w })
            brain.bridge = bridge
            await bridge.start()
            try? await Task.sleep(for: .milliseconds(200))
            _ = await bridge.callOwner(opening: "Hi")
            await until("hang up") { self.hungUp(line) }
            XCTAssertEqual(brain.answers.get().first, expect, said)
            XCTAssertTrue(sayings(line).contains("say:Send it?"), said)
            XCTAssertTrue(sayings(line).contains("say:\(reply)"), said)
            await bridge.stop()
        }
    }

    func testNoQuestionOutsideACall() async {
        let line = FakeLine()
        let bridge = make(line)
        await bridge.start()
        await signedIn(bridge)
        let outside = await bridge.askYesNo("Send it?")
        XCTAssertNil(outside)
        XCTAssertTrue(sayings(line).isEmpty)
        await bridge.stop()
    }

    func testAMacQuestionIsNeverPutToThePhone() async {
        // A question that comes from outside the phone's own turn (a Mac conversation running at the same time) gets no answer from the phone.
        final class Mac: Brain, @unchecked Sendable {
            var bridge: PhoneBridge?
            let got = Box<[Bool?]>([])
            func reply(to text: String, image: ImageData?, onEvent: @escaping @Sendable (TurnEvent) -> Void) async -> TurnOutcome {
                let outside = await Task.detached { await self.bridge?.askYesNo("Send it?") }.value
                got.update { $0.append(outside) }
                return TurnOutcome(messages: [], finalText: "Okay.", status: .completed)
            }
        }
        let line = FakeLine(); line.heards = ["h1", "h2"]
        let brain = Mac()
        let bridge = make(line, brain: brain, transcribe: { s in s == [1] ? "send it" : "goodbye" })
        brain.bridge = bridge
        await bridge.start()
        await signedIn(bridge)
        _ = await bridge.callOwner(opening: "Hi")
        await until("hang up") { self.hungUp(line) }
        XCTAssertEqual(brain.got.get().count, 1)
        XCTAssertNil(brain.got.get().first ?? false)
        XCTAssertFalse(sayings(line).contains("say:Send it?"))
        await bridge.stop()
    }

    func testASecondReaderNeverLeavesTheFirstHanging() async {
        let box = PhoneMailbox()
        async let first = box.next(timeout: 5)
        try? await Task.sleep(for: .milliseconds(100))
        async let second = box.next(timeout: 5)
        try? await Task.sleep(for: .milliseconds(100))
        box.push(.registered)
        let (a, b) = await (first, second)
        XCTAssertNil(a)                 // let go, not hung
        XCTAssertEqual(b, .registered)
    }

    func testOwnerLineInEveryUsualForm() {
        var s = PhoneSettings(); s.enabled = true; s.lineName = "my-mac"; s.ownerLine = "me"
        for ok in ["sip:me@sip.linphone.org", "sips:me@sip.linphone.org", "<sip:me@sip.linphone.org>", "\"Me\" <sip:me@sip.linphone.org;transport=tls>",
                   "sip:ME@sip.linphone.org:5061", "me"] { XCTAssertTrue(s.isOwner(ok), ok) }
        for bad in ["sip:me2@sip.linphone.org", "sip:me@other.example", "sip:you@sip.linphone.org", "", "sip:@sip.linphone.org"] { XCTAssertFalse(s.isOwner(bad), bad) }
    }

    func testAssistantsVoiceBecomesA16kMonoFileThePhoneCanPlay() throws {
        // 0.5 s of a 440 Hz tone at 24 kHz, as the voice engine hands it over.
        let rate = 24000.0, frames = 12000
        let fmt = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate, channels: 1, interleaved: true)!
        let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(frames))!
        buf.frameLength = AVAudioFrameCount(frames)
        for i in 0..<frames { buf.int16ChannelData![0][i] = Int16(8000 * sin(2 * .pi * 440 * Double(i) / rate)) }
        let src = FileManager.default.temporaryDirectory.appendingPathComponent("t-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: src) }
        do { let f = try AVAudioFile(forWriting: src, settings: fmt.settings, commonFormat: .pcmFormatInt16, interleaved: true); try f.write(from: buf) }
        let path = try PhoneAudio.live.playable(Data(contentsOf: src))
        defer { try? FileManager.default.removeItem(atPath: path) }
        let d = try Data(contentsOf: URL(fileURLWithPath: path))
        XCTAssertEqual(String(decoding: d[0..<4], as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: d[36..<40], as: UTF8.self), "data")   // a plain header
        XCTAssertEqual(Int(d[22]), 1)                                        // mono
        XCTAssertEqual(Int(d[24]) | Int(d[25]) << 8, 16000)                  // 16 kHz
        XCTAssertEqual(Int(d[34]), 16)                                       // 16-bit
        let back = PhoneAudio.live.samples(path)
        XCTAssertEqual(Double(back.count), 8000, accuracy: 200)              // 0.5 s at 16 kHz
        XCTAssertGreaterThan(back.map(abs).max() ?? 0, 0.1)                  // it is sound, not silence
        PhoneAudio.live.discard(path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    func testPhoneWords() {
        XCTAssertTrue(PhoneBridge.isGoodbye("Goodbye!"))
        XCTAssertTrue(PhoneBridge.isGoodbye("ok, bye"))
        XCTAssertTrue(PhoneBridge.isGoodbye("Please hang up."))
        XCTAssertFalse(PhoneBridge.isGoodbye("what does bye mean in French"))
        XCTAssertEqual(PhoneBridge.forPhone("**Hello** see https://x.example/a now"), "Hello see now")
        XCTAssertLessThanOrEqual(PhoneBridge.forPhone(String(repeating: "One sentence here. ", count: 60)).count, 450)
        XCTAssertTrue(PhoneBridge.forPhone(String(repeating: "One sentence here. ", count: 60)).hasSuffix("."))
    }
}

final class PhoneToolTests: XCTestCase {
    func testPlacesTheCallWithTheOpeningLine() async throws {
        let seen = Box<[String]>([])
        let tool = PhoneTool.make(place: { line in seen.update { $0.append(line) }; return true })
        XCTAssertEqual(tool.declaration.name, "call_me")
        XCTAssertEqual(tool.classify(.object(["opening": .string("Hi")])), .act)
        let r = try await tool.run(.object(["opening": .string("Hi, it's Almost Human.")]), ToolContext(turn: 1, callID: "t"))
        XCTAssertEqual(r.status, .ok)
        XCTAssertEqual(seen.get(), ["Hi, it's Almost Human."])
    }

    func testRefusesWithoutAnOpeningOrWhenItCannotRing() async throws {
        let tool = PhoneTool.make(place: { _ in false })
        let empty = try await tool.run(.object(["opening": .string("  ")]), ToolContext(turn: 1, callID: "t"))
        let busy = try await tool.run(.object(["opening": .string("Hi")]), ToolContext(turn: 1, callID: "t"))
        XCTAssertEqual(empty.status, .failed, "no opening line must fail")
        XCTAssertEqual(busy.status, .failed, "a call that can't be placed must say so")
    }
}

final class CallAfterTests: XCTestCase {
    func testKeepsTheCallForWhenTheAgentEndsAndSaysNothingMore() async throws {
        let kept = Box<[String]>([])
        let tool = PhoneTool.make(place: { _ in XCTFail("must not ring now"); return true },
                                  afterAgent: { line, id in kept.update { $0.append("\(line)|\(String(describing: id))") }; return 7 })
        let r = try await tool.run(.object(["opening": .string("Your report is ready."), "after_agent": .bool(true)]), ToolContext(turn: 1, callID: "t"))
        XCTAssertEqual(r.status, .ok)
        XCTAssertEqual(kept.get(), ["Your report is ready.|nil"])
    }

    func testFailsPlainlyWhenNoAgentIsGoing() async throws {
        let tool = PhoneTool.make(place: { _ in true }, afterAgent: { _, _ in nil })
        let r = try await tool.run(.object(["opening": .string("Hi"), "after_agent": .bool(true)]), ToolContext(turn: 1, callID: "t"))
        XCTAssertEqual(r.status, .failed)
    }

    func testAnOpeningStaysShort() {
        let long = String(repeating: "Kolkata has a long wait for slots. ", count: 30)
        let short = PhoneTool.shortOpening(long)
        XCTAssertLessThanOrEqual(short.count, 240)
        XCTAssertTrue(short.hasSuffix("."))
        XCTAssertEqual(PhoneTool.shortOpening("Hi there."), "Hi there.")
    }
}

final class CallSchedulerTests: XCTestCase {
    func testRingsAfterTheWaitWithTheSameLine() async throws {
        let seen = Box<[String]>([]), waits = Box<[Duration]>([])
        let sc = CallScheduler(place: { l in seen.update { $0.append(l) }; return true }, sleep: { d in waits.update { $0.append(d) } })
        let tool = PhoneTool.make(place: { _ in XCTFail("must not ring now"); return true }, later: { l, m in await sc.schedule(l, minutes: m) })
        let r = try await tool.run(.object(["opening": .string("Time for the washroom."), "minutes": .number(2)]), ToolContext(turn: 1, callID: "t"))
        XCTAssertEqual(r.status, .ok)
        for _ in 0..<100 where seen.get().isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(seen.get(), ["Time for the washroom."])
        XCTAssertEqual(waits.get().first, .seconds(120))
    }

    func testRefusesBadMinutesAndTooMany() async throws {
        let sc = CallScheduler(place: { _ in true }, sleep: { _ in try? await Task.sleep(for: .seconds(60)) })
        let zero = await sc.schedule("Hi", minutes: 0), huge = await sc.schedule("Hi", minutes: 1441)
        XCTAssertFalse(zero); XCTAssertFalse(huge)
        for _ in 0..<5 { let ok = await sc.schedule("Hi", minutes: 1); XCTAssertTrue(ok) }
        let sixth = await sc.schedule("Hi", minutes: 1)
        XCTAssertFalse(sixth)
        await sc.cancelAll()
    }

    func testBusyLineIsRetriedThenGivenUp() async throws {
        let tries = Box<Int>(0)
        let sc = CallScheduler(place: { _ in tries.update { $0 += 1 }; return false }, sleep: { _ in })
        _ = await sc.schedule("Hi", minutes: 1)
        for _ in 0..<100 where await sc.count > 0 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(tries.get(), 6)
    }

    func testWithoutLaterTheToolSaysItCannot() async throws {
        let tool = PhoneTool.make(place: { _ in true })
        let r = try await tool.run(.object(["opening": .string("Hi"), "minutes": .number(2)]), ToolContext(turn: 1, callID: "t"))
        XCTAssertEqual(r.status, .failed)
    }
}

final class CallAskTests: XCTestCase {
    func testTheOwnersWordsAskForACallAfterSomething() {
        XCTAssertTrue(PhoneTool.asksForCallAfter("I want you to research Samsonite in the background and call me once you get the report."))
        XCTAssertTrue(PhoneTool.asksForCallAfter("After that, give me a call"))
        XCTAssertFalse(PhoneTool.asksForCallAfter("Call me"), "a plain call now is the call tool's job")
        XCTAssertFalse(PhoneTool.asksForCallAfter("Research Samsonite when you can"))
    }
}
