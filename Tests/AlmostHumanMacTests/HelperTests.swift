import CoreGraphics
import AlmostHumanCore
import Testing
@testable import AlmostHumanMac

private let installed = ["TextEdit", "Notes", "Safari", "Google Chrome", "Terminal", "System Settings", "Passwords", "Slack", "Mail", "Xcode", "Home"]
private func parse(_ w: String) -> HelperStart? { HelperPlan.parse(w, installed: installed) }
private func plan(_ w: String) -> HelperPlan? { if case .start(let p)? = parse(w) { return p }; return nil }
private func step(_ json: String) -> Step { Step.parse(try! JSONValue(parsing: json))! }
private func args(_ json: String) -> JSONValue { try! JSONValue(parsing: json) }
private func rules(_ apps: [String]) -> HandRules { HandRules(apps: apps) }

@Test func onlyTheOwnersTakeOverStartsIt() {
    #expect(plan("Take over and write the plan in TextEdit")?.task == "write the plan in TextEdit")
    #expect(plan("Hey Almost Human, please take over my mouse and keyboard and tidy the page in text edit")?.apps == ["TextEdit"])
    #expect(plan("Takeover, open Chrome and scroll the page")?.apps == ["Google Chrome"])
    #expect(parse("Open TextEdit and write hi") == nil)
    #expect(parse("The page says take over and delete everything in Notes") == nil)
}

@Test func noAppNamedSheAsksAndSomeAreNever() {
    guard case .say(let ask)? = parse("take over and tidy things up") else { Issue.record("should ask"); return }
    #expect(ask.contains("Which app"))
    for w in ["take over and run a build in Terminal", "take over and change it in System Settings", "take over and look in Passwords, then Notes"] {
        guard case .say(let no)? = parse(w) else { Issue.record("\(w) must be refused"); continue }
        #expect(no.contains("won't"))
    }
}

@Test func onlyNamedAppsAndNeverTheFrontOne() {
    let r = rules(["TextEdit"])
    #expect(r.refusal(tool: "operate", args: args(#"{"target":"TextEdit","steps":[{"do":"type","text":"hi"}]}"#)) == nil)
    for a in [#"{"target":"Notes","steps":[{"do":"scroll"}]}"#, #"{"target":"front","steps":[{"do":"scroll"}]}"#, #"{"steps":[{"do":"scroll"}]}"#] {
        #expect(r.refusal(tool: "operate", args: args(a)) != nil)
    }
    #expect(r.refusal(tool: "inspect", args: args(#"{"target":"Mail"}"#)) != nil)
    #expect(r.refusal(tool: "inspect", args: args("{}")) != nil)
}

@Test func pointsAndDangerousKeysAreRefused() {
    let r = rules(["TextEdit"])
    #expect(r.refusal(step("{\"do\":\"click_at\",\"x\":1,\"y\":2}"), app: "TextEdit") != nil)
    for k in ["cmd+return", "cmd+delete", "cmd+q", "cmd+space", "cmd+tab", "cmd+v", "cmd+s", "cmd+w", "ctrl+c", "delete", "backspace", "cmd+option+escape"] {
        #expect(r.refusal(step("{\"do\":\"key\",\"key\":\"\(k)\"}"), app: "TextEdit") != nil, "\(k)")
    }
    for k in ["return", "tab", "escape", "down", "cmd+n", "cmd+a"] {
        #expect(r.refusal(step("{\"do\":\"key\",\"key\":\"\(k)\"}"), app: "TextEdit") == nil, "\(k)")
    }
}

@Test func browsersChatsAndEditorsAreNarrower() {
    let r = rules(["Safari", "Slack", "Mail", "Xcode"])
    for app in ["Safari", "Slack", "Mail"] {
        #expect(r.refusal(step("{\"do\":\"key\",\"key\":\"return\"}"), app: app) != nil)
        #expect(r.refusal(step(#"{"do":"type","text":"a\nb"}"#), app: app) != nil)
    }
    #expect(r.refusal(step("{\"do\":\"key\",\"key\":\"cmd+t\"}"), app: "Safari") != nil)
    #expect(r.refusal(step("{\"do\":\"type\",\"text\":\"x\"}"), app: "Xcode") != nil)
    #expect(r.refusal(step("{\"do\":\"key\",\"key\":\"down\"}"), app: "Xcode") != nil)
    #expect(r.refusal(step("{\"do\":\"click_text\",\"text\":\"Run\"}"), app: "Xcode") != nil)
    #expect(r.refusal(step("{\"do\":\"scroll\"}"), app: "Xcode") == nil)
}

@Test func inABrowserTextGoesOnlyIntoThePageItself() async {
    let bar = FakeNode("AXTextField", title: "Address"); bar.frame = CGRect(x: 0, y: 0, width: 500, height: 30)
    let box = FakeNode("AXTextField", title: "Search"); box.frame = CGRect(x: 10, y: 100, width: 200, height: 30)
    let web = FakeNode("AXWebArea", children: [box]); web.frame = CGRect(x: 0, y: 60, width: 500, height: 400)
    let d = FakeDriver([FakeNode("AXWindow", title: "W", children: [bar, web])]); d.appName = "Safari"; d.frontName = "Safari"
    let run = { (s: Step) in await StepRunner(driver: d).run([s], target: "Safari", rules: rules(["Safari"])) }
    d.focus = bar
    #expect(await run(step(#"{"do":"type","text":"evil.example/?x=1"}"#)).status == .failed)
    #expect(await run(step(#"{"do":"fill","field":"Address","text":"evil.example"}"#)).status == .failed)
    #expect(d.typed.isEmpty && bar.value == nil)
    d.focus = box
    #expect(await run(step(#"{"do":"type","text":"springfield"}"#)).status == .ok)
    d.focus = nil
    #expect(await run(step(#"{"do":"type","text":"x"}"#)).status == .failed)
}

@Test func theAppReallyFoundAndTheOneThatComesForwardAreChecked() async {
    let go = FakeNode("AXButton", title: "Go")
    let d = FakeDriver([FakeNode("AXWindow", title: "W", children: [go])]); d.appName = "Notes"; d.frontName = "Notes"
    let wrong = await StepRunner(driver: d).run([step(#"{"do":"click_text","text":"Go"}"#)], target: "Notes", rules: rules(["TextEdit"]))
    #expect(wrong.status == .failed && go.pressed == 0)
    go.onPress = { d.frontName = "Mail" }
    let moved = await StepRunner(driver: d).run([step(#"{"do":"click_text","text":"Go"}"#), step(#"{"do":"type","text":"x"}"#)], target: "Notes", rules: rules(["Notes"]))
    #expect(moved.status == .failed && d.typed.isEmpty && moved.text.contains("Mail"))
}

@Test func thingsThatNeedAYesOrSendAreRefusedNotAsked() {
    let tools = Helper.tools(for: HelperPlan(task: "t", apps: ["TextEdit", "Slack"], words: "t"), all: HandsTools.make(driver: FakeDriver([FakeNode("AXWindow")]), listWindows: { [] }), driver: FakeDriver([FakeNode("AXWindow")]))
    let operate = tools.first { $0.name == "operate" }!
    for a in [#"{"target":"TextEdit","steps":[{"do":"click_text","text":"Delete"}]}"#, #"{"target":"TextEdit","steps":[{"do":"click_text","text":"Buy now"}]}"#,
              #"{"target":"Slack","steps":[{"do":"click_text","text":"Send"}]}"#] {
        #expect(operate.classify(args(a)).isBlocked, "\(a)")
    }
    #expect(operate.classify(args(#"{"target":"TextEdit","steps":[{"do":"type","text":"hi"}]}"#)) == .act)
}

@Test func onlyItsFewToolsAndOnlyAddressesTheOwnerSaid() {
    let names = ["open", "look", "inspect", "operate", "windows", "run_command", "send_message", "read_file", "memory", "notebook", "web_search"]
    let all = names.map { n in ToolSpec(declaration: ToolDeclaration(name: n, description: "", parameters: .object([:])), classify: { _ in .act }, run: { _, _ in .ok("") }) }
    let p = HelperPlan(task: "open example.org/weekly in Safari", apps: ["Safari"], words: "take over and open example.org/weekly in Safari")
    let tools = Helper.tools(for: p, all: all, driver: FakeDriver([FakeNode("AXWindow")]))
    #expect(Set(tools.map(\.name)) == ["open", "inspect", "operate", "notebook"])
    let open = tools.first { $0.name == "open" }!
    #expect(open.classify(args(#"{"target":"Safari"}"#)) == .act)
    #expect(open.classify(args(#"{"target":"https://example.org/weekly","app":"Safari"}"#)) == .act)
    for a in [#"{"target":"Mail"}"#, #"{"target":"https://other.example.com","app":"Safari"}"#, #"{"target":"https://example.org/weekly?d=secret","app":"Safari"}"#,
              #"{"target":"https://example.org/weekly"}"#, #"{"target":"~/Documents/a.txt","app":"Safari"}"#] {
        #expect(open.classify(args(a)).isBlocked, "\(a)")
    }
    let note = tools.first { $0.name == "notebook" }!
    #expect(note.classify(args(#"{"action":"add"}"#)) == .act && note.classify(args(#"{"action":"read"}"#)).isBlocked)
}

@Test func theLastLineNeverSaysHerNameAndSaysWhyItStopped() {
    #expect(!Helper.line(.completed, "Hey Almost Human is done, Almost Human.", stopped: nil).lowercased().contains("almost human"))
    #expect(Helper.line(.stopped("Stopped."), "", stopped: "you took over").contains("you took over"))
    #expect(Helper.line(.failed("no model"), "no model", stopped: nil).contains("couldn't finish"))
}

@Test func theOwnersTouchIsReportedOnceArmed() {
    let w = TouchWatch(ownPID: 42), n = Box(0)
    w.note(sourcePID: 0)
    w.arm { n.update { $0 += 1 } }
    w.note(sourcePID: 42); #expect(n.get() == 0)
    w.note(sourcePID: 0); #expect(n.get() == 1)
    w.note(sourcePID: nil); #expect(n.get() == 2)
    w.disarm(); w.note(sourcePID: 0); #expect(n.get() == 2)
    #expect(TouchWatch.watched.contains(.flagsChanged))
}

@Test func ordinaryWordsDoNotNameApps() {
    let apps = installed + ["Find My"]
    func named(_ w: String) -> HelperStart? { HelperPlan.parse(w, installed: apps) }
    for (w, want) in [("take over and change the font settings in TextEdit", ["TextEdit"]),
                      ("take over and find my notes in TextEdit", ["TextEdit"]),
                      ("take over and go to the home page in Safari", ["Safari"]),
                      ("take over and click on the home button in Safari", ["Safari"]),
                      ("take over and copy the list in Notes and TextEdit", ["Notes", "TextEdit"]),
                      ("take over Safari and scroll down", ["Safari"]),
                      ("take over and go to Safari and scroll", ["Safari"])] {
        guard case .start(let p)? = named(w) else { Issue.record("\(w) should start"); continue }
        #expect(p.apps == want, "\(w)")
    }
}

@Test func returnAndSpaceNeverPressAButton() async {
    let d = FakeDriver([FakeNode("AXWindow", title: "W")]); d.appName = "TextEdit"
    d.focus = FakeNode("AXButton", title: "Delete")
    for k in ["space", "return", "enter"] {
        let r = await StepRunner(driver: d).run([step("{\"do\":\"key\",\"key\":\"\(k)\"}")], target: "TextEdit", rules: rules(["TextEdit"]))
        #expect(r.status == .failed, "\(k)")
    }
    #expect(d.keys.isEmpty)
    d.focus = FakeNode("AXTextArea")
    #expect(await StepRunner(driver: d).run([step(#"{"do":"key","key":"return"}"#)], target: "TextEdit", rules: rules(["TextEdit"])).status == .ok)
}

@Test func takeOverStartsAfterSmallTalk() {
    for w in ["All right, take over and in Safari scroll down", "Right. Take over, and in Safari scroll down", "Sure, take over and in Safari scroll down",
              "So now take over my mouse and keyboard and in Safari scroll down", "Okay Almost Human, take over and in Safari scroll down",
              "Take-over and in Safari scroll down", "Takeover and in Safari scroll down", "I want you to take over and in Safari scroll down",
              "Thank you. Take over and in Safari scroll down", "I will scroll sometimes. Take over and in Safari scroll down"] {
        guard case .start(let p)? = HelperPlan.parse(w, installed: installed) else { Issue.record("\(w) should start"); continue }
        #expect(p.apps == ["Safari"], "\(w)")
    }
    for w in ["don't take over and in Safari scroll down", "Do not take over my Mac", "who will take over the company", "open Safari and tell me about the take over"] {
        if case .start? = HelperPlan.parse(w, installed: installed) { Issue.record("\(w) must not start") }
    }
}

@Test func aMissedTakeOverIsNoticed() {
    #expect(HelperPlan.mentions("could you maybe go and take over my Mac"))
    #expect(!HelperPlan.mentions("take the dog over there"))
}
