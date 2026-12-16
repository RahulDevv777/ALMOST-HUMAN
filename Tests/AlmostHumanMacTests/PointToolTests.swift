import CoreGraphics
import Foundation
import Testing
import AlmostHumanCore
@testable import AlmostHumanMac

private final class Rings: RingShower, @unchecked Sendable {
    private let lock = NSLock()
    private var _shown: [CGRect] = []
    var onScreen = true
    var shown: [CGRect] { lock.withLock { _shown } }
    func show(_ rect: CGRect, over app: String) async -> Bool { lock.withLock { _shown.append(rect) }; return onScreen }
}

private func node(_ role: String, _ title: String? = nil, at: CGRect, _ children: [FakeNode] = []) -> FakeNode {
    let n = FakeNode(role, title: title, children: children)
    n.frame = at
    return n
}
private func window(_ children: [FakeNode]) -> FakeNode { node("AXWindow", at: CGRect(x: 100, y: 100, width: 800, height: 600), children) }

private func point(_ root: FakeNode, _ json: String, rings: Rings = Rings(), driver: FakeDriver? = nil) async throws -> (ToolResult, Rings) {
    let tool = PointTool.make(driver: driver ?? FakeDriver([root]), ring: rings)
    let args = try JSONValue(parsing: json)
    return (try await tool.run(args, ToolContext(turn: 1, callID: "a")), rings)
}

private let attach = CGRect(x: 200, y: 200, width: 60, height: 24)

@Test func oneRingGoesRoundTheOneMatch() async throws {
    let (r, rings) = try await point(window([node("AXButton", "Attach", at: attach), node("AXButton", "Send", at: CGRect(x: 300, y: 200, width: 60, height: 24))]), #"{"text":"attach"}"#)
    #expect(r.status == .ok && r.text.contains("Attach") && rings.shown == [attach])
}

@Test func anExactNameBeatsALongerOne() async throws {
    let (_, rings) = try await point(window([node("AXButton", "Attach file from cloud", at: CGRect(x: 120, y: 120, width: 60, height: 24)), node("AXButton", "Attach", at: attach)]), #"{"text":"Attach"}"#)
    #expect(rings.shown == [attach])
}

@Test func twoAlikeDrawsNothingUnlessToldNearWhat() async throws {
    let other = CGRect(x: 200, y: 500, width: 60, height: 24)
    let root = window([node("AXButton", "Edit", at: attach), node("AXButton", "Edit", at: other), node("AXButton", "Address", at: CGRect(x: 270, y: 500, width: 80, height: 24))])
    let (r, rings) = try await point(root, #"{"text":"Edit"}"#)
    #expect(r.status == .failed && rings.shown.isEmpty)
    let (_, near) = try await point(root, #"{"text":"Edit","beside":"Address"}"#)
    #expect(near.shown == [other])
}

@Test func nothingIsDrawnForWhatIsMissingHiddenOrScrolledAway() async throws {
    let away = node("AXScrollArea", at: CGRect(x: 100, y: 100, width: 800, height: 200), [node("AXButton", "Below", at: CGRect(x: 200, y: 500, width: 60, height: 24))])
    let outside = node("AXButton", "Outside", at: CGRect(x: 2000, y: 2000, width: 60, height: 24))
    let flat = node("AXButton", "Flat", at: .zero)
    let nowhere = FakeNode("AXButton", title: "Nowhere"); nowhere.frame = nil
    for words in ["Missing", "Below", "Outside", "Flat", "Nowhere", ""] {
        let (r, rings) = try await point(window([away, outside, flat, nowhere]), #"{"text":"\#(words)"}"#)
        #expect(r.status == .failed && rings.shown.isEmpty, "\(words)")
        if !words.isEmpty { #expect(r.text.contains("don't click")) }
    }
}

@Test func anAppThatIsNotInFrontIsNotRinged() async throws {
    let driver = FakeDriver([window([node("AXButton", "Attach", at: attach)])])
    driver.frontName = "Safari"
    let (r, rings) = try await point(window([]), #"{"text":"Attach","target":"Mail"}"#, driver: driver)
    #expect(r.status == .failed && r.text.contains("front") && rings.shown.isEmpty)
}

@Test func aRingThatLandsOnNoScreenIsSaidSo() async throws {
    let rings = Rings(); rings.onScreen = false
    let (r, _) = try await point(window([node("AXButton", "Attach", at: attach)]), #"{"text":"Attach"}"#, rings: rings)
    #expect(r.status == .failed)
}

@Test func pointingOnlyLooksAndNeverTouches() async throws {
    let b = node("AXButton", "Delete", at: attach)
    let driver = FakeDriver([window([b])])
    let tool = PointTool.make(driver: driver, ring: Rings())
    #expect(tool.classify(try JSONValue(parsing: #"{"text":"Delete"}"#)) == .observe)
    #expect(tool.classify(try JSONValue(parsing: #"{"text":"Delete","target":"1Password"}"#)).isBlocked)
    _ = try await tool.run(try JSONValue(parsing: #"{"text":"Delete"}"#), ToolContext(turn: 1, callID: "a"))
    #expect(b.pressed == 0 && b.focused == 0 && driver.clicks.isEmpty && driver.keys.isEmpty)
}

@Test func theRingIsPlacedFromTheTopOfTheMainScreen() {
    #expect(RingPlace.cocoa(CGRect(x: 10, y: 20, width: 30, height: 40), primaryHeight: 956) == CGRect(x: 10, y: 896, width: 30, height: 40))
    // A screen above the main one has negative top-left y.
    #expect(RingPlace.cocoa(CGRect(x: 0, y: -100, width: 10, height: 10), primaryHeight: 956).minY == 1046)
}

@Test func aSpotUnderAnotherAppsWindowCountsAsCovered() {
    let spot = CGRect(x: 200, y: 200, width: 60, height: 24)
    let mail = (owner: "Mail", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
    let other = (owner: "Music", frame: CGRect(x: 180, y: 180, width: 200, height: 200))
    let own = (owner: "Almost Human", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
    #expect(!RingPlace.covered(spot, app: "Mail", windows: [own, mail, other]))
    #expect(RingPlace.covered(spot, app: "Mail", windows: [other, mail]))
}

@Test func theWordsBesideItAreNotKeptInTheLog() throws {
    let kept = "\(Redactor.args(try JSONValue(parsing: #"{"text":"Reply","beside":"Quarterly figures"}"#)))"
    #expect(!kept.contains("Quarterly") && !kept.contains("Reply"))
}

@Test func helpersCannotPoint() {
    let tool = PointTool.make(driver: FakeDriver([FakeNode("AXWindow")]), ring: Rings())
    let plan = HelperPlan(task: "tidy", apps: ["Mail"], words: "take over and tidy Mail")
    #expect(Helper.tools(for: plan, all: [tool], driver: FakeDriver([FakeNode("AXWindow")])).isEmpty)
}

private struct Edges: ScreenEdges {
    let list: [EdgeItem]
    func items() async -> [EdgeItem] { list }
}
private let wifi = EdgeItem(place: "menu bar", text: "Wi-Fi", frame: CGRect(x: 1200, y: 0, width: 30, height: 24))
private let edges = Edges(list: [EdgeItem(place: "menu bar", text: "Battery", frame: CGRect(x: 1240, y: 0, width: 30, height: 24)), wifi,
                                 EdgeItem(place: "Dock", text: "Safari", frame: CGRect(x: 600, y: 860, width: 60, height: 60))])

private func pointEdge(_ json: String, front: FakeNode = window([node("AXButton", "Send", at: attach)])) async throws -> (ToolResult, Rings) {
    let rings = Rings()
    let tool = PointTool.make(driver: FakeDriver([front]), ring: rings, edges: edges)
    return (try await tool.run(try JSONValue(parsing: json), ToolContext(turn: 1, callID: "a")), rings)
}

// 2026-12-16: "where's the Wi-Fi icon?" drew nothing: pointing only searched the app in front.
@Test(arguments: [#"{"text":"Wi-Fi","target":"screen"}"#, #"{"text":"wifi icon","target":"menu bar"}"#, #"{"text":"WiFi"}"#,
                  #"{"text":"Wi\u2011Fi","target":"front"}"#])
func aMenuBarIconIsRinged(_ json: String) async throws {
    let (r, rings) = try await pointEdge(json)
    #expect(r.status == .ok && r.text.contains("menu bar") && rings.shown == [wifi.frame])
}

@Test func aDockIconIsRinged() async throws {
    let (r, rings) = try await pointEdge(#"{"text":"Safari","target":"Dock"}"#)
    #expect(r.status == .ok && r.text.contains("Dock") && rings.shown.count == 1)
}

@Test func theAppInFrontStillComesFirst() async throws {
    let (r, rings) = try await pointEdge(#"{"text":"Send"}"#)
    #expect(r.status == .ok && rings.shown == [attach])
}

@Test func nothingThatFitsDrawsNothing() async throws {
    let (r, rings) = try await pointEdge(#"{"text":"Printer","target":"menu bar"}"#)
    if case .failed = r.status {} else { Issue.record("expected failed") }
    #expect(rings.shown.isEmpty)
}

// 2026-12-16: Wi-Fi still wasn't found; an icon is now matched by every name it has, macOS's own id included.
@Test func anIconIsFoundByAnyOfItsNames() {
    let item = EdgeItem(place: "menu bar", text: "Control Centre item", frame: CGRect(x: 1, y: 0, width: 20, height: 20), also: ["wifi"], apple: true)
    #expect(EdgeMatch.best("Wi-Fi", in: [item]) == item)
}

@Test func theLogNamesOnlyMacOSsOwnIcons() {
    let items = [EdgeItem(place: "menu bar", text: "Wi-Fi", frame: .zero, apple: true),
                 EdgeItem(place: "menu bar", text: "SomeApp", frame: .zero), EdgeItem(place: "Dock", text: "Safari", frame: .zero, apple: true)]
    let line = EdgeMatch.seen(items)
    #expect(line.contains("2 menu-bar icons") && line.contains("Wi-Fi") && !line.contains("SomeApp"))
}

@Test func ringsDrawnTogetherStayTogether() {
    let t = Date()
    #expect(!RingGroup.stale(drawnAt: t, now: t.addingTimeInterval(1)))
    #expect(RingGroup.stale(drawnAt: t, now: t.addingTimeInterval(5)))
}

// The pointer (owner, 2026-12-16): quick, curved, and its tip is where it points.
@Test func thePointerGlidesQuicklyOnACurve() {
    #expect(PointerPath.duration(distance: 0) >= 0.18 && PointerPath.duration(distance: 5000) <= 0.36)
    #expect(PointerPath.ease(0) == 0 && PointerPath.ease(1) == 1 && PointerPath.ease(0.5) == 0.5)
    let a = CGPoint(x: 0, y: 0), b = CGPoint(x: 400, y: 0), c = PointerPath.bend(from: a, to: b)
    #expect(PointerPath.point(from: a, bend: c, to: b, t: 0) == a && PointerPath.point(from: a, bend: c, to: b, t: 1) == b)
    #expect(PointerPath.point(from: a, bend: c, to: b, t: 0.5).y != 0)   // not a straight robot line
    let box = PointerPath.shape().boundingBoxOfPath
    #expect(box.minX >= 2 && box.maxY <= 32 && box.contains(CGPoint(x: PointerPath.tip.x + 1, y: PointerPath.tip.y - 2)))
}

// 2026-12-16: "show me the search icon" was looked for only in the menu bar while it was in the window in front.
@Test func aButtonAskedForInTheMenuBarIsFoundInTheWindowInFront() async throws {
    let search = CGRect(x: 300, y: 150, width: 24, height: 24)
    let front = window([node("AXButton", "Plugins", at: attach), node("AXButton", "Search", at: search)])
    let (r, rings) = try await pointEdge(#"{"text":"Search","target":"menu bar"}"#, front: front)
    #expect(r.status == .ok && rings.shown == [search])
    #expect(r.text.contains("if it isn't what they asked for"))
}
