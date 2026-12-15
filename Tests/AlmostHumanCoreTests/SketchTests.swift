import CoreGraphics
import Foundation
import Testing
@testable import AlmostHumanCore

private func part(_ label: String, _ more: [String: JSONValue] = [:]) -> JSONValue {
    var o: [String: JSONValue] = ["label": .string(label), "say": .string("A short line about \(label).")]
    for (k, v) in more { o[k] = v }
    return .object(o)
}

private func args(_ kind: String, _ parts: [JSONValue], _ more: [String: JSONValue] = [:]) -> [String: JSONValue] {
    var a: [String: JSONValue] = ["kind": .string(kind), "title": .string("How it works"), "parts": .array(parts)]
    for (k, v) in more { a[k] = v }
    return a
}

private func rects(_ p: SketchPlan) -> [CGRect] {
    p.marks.compactMap { m -> CGRect? in
        switch m.shape {
        case .box(let r), .ellipse(let r), .prop(_, let r), .drawing(_, let r), .wash(let r): return r
        case .text(_, let r, _, _): return r
        case .path: return nil
        }
    }
}

private func everyKind() throws -> [Sketch] {
    [
        try SketchReader.read(args("flow", (1...7).map { part("Step \($0)", ["detail": .string("a note")]) })),
        try SketchReader.read(args("cycle", (1...6).map { part("Stage \($0)") })),
        try SketchReader.read(args("tree", [part("Animals"), part("Mammals"), part("Birds"), part("Dogs", ["parent": .number(1)]), part("Cats", ["parent": .number(1)]), part("Owls", ["parent": .number(2)])])),
        try SketchReader.read(args("compare", [part("Python", ["detail": .string("easy; slow; huge library")]), part("C", ["detail": .string("fast; hard")])])),
        try SketchReader.read(args("sequence", [part("You → Shop: order"), part("Shop → Bank: charge"), part("Bank → Shop: ok"), part("Shop → Shop: pack")])),
        try SketchReader.read(args("roadmap", (1...6).map { part("Topic \($0)") }, ["current": .number(2)])),
        try SketchReader.read(args("code", [part("Make a list", ["lines": .string("1")]), part("Loop over it", ["lines": .string("2-3")])],
                                   ["code": .string("names = [\"a\", \"b\"]\nfor n in names:\n    print(n)")])),
        try SketchReader.read(args("scene", [part("You", ["prop": .string("person"), "detail": .string("types")]), part("Laptop", ["prop": .string("laptop")]), part("Google", ["prop": .string("server")])])),
    ]
}

@Test func everyKindFitsInsideItsBoard() throws {
    for s in try everyKind() {
        let p = SketchLayout.plan(s)
        let board = CGRect(origin: .zero, size: p.size)
        for r in rects(p) { #expect(board.insetBy(dx: -1, dy: -1).contains(r), "\(s.kind) \(r) outside \(p.size)") }
        for m in p.marks { #expect((0..<p.says.count).contains(m.step), "\(s.kind) step \(m.step)") }
        #expect(p.size.height > 100 && p.size.height < 600)
    }
}

@Test func boxesNeverOverlap() throws {
    for s in try everyKind() {
        let boxes = SketchLayout.plan(s).marks.compactMap { m -> CGRect? in if case .box(let r) = m.shape, !m.accent { return r }; return nil }
        for i in boxes.indices { for j in boxes.indices where j > i && s.kind != .code {
            #expect(!boxes[i].insetBy(dx: 1, dy: 1).intersects(boxes[j]), "\(s.kind) boxes \(i) and \(j)")
        } }
    }
}

@Test func codeTypesTheCodeFirstThenExplains() throws {
    let s = try everyKind().first { $0.kind == .code }!
    let p = SketchLayout.plan(s)
    #expect(p.says.count == 3 && p.says[0].isEmpty)
    #expect(s.parts[1].lines == 2...3)
}

@Test func badDrawingsAreRefusedPlainly() {
    #expect(throws: SketchReader.Refused.self) { try SketchReader.read(args("flow", [part("Only one")])) }
    #expect(throws: SketchReader.Refused.self) { try SketchReader.read(args("painting", [part("a"), part("b")])) }
    #expect(throws: SketchReader.Refused.self) { try SketchReader.read(args("sequence", [part("no arrow here")])) }
    #expect(throws: SketchReader.Refused.self) { try SketchReader.read(args("flow", [part(String(repeating: "x", count: 40)), part("b")])) }
    #expect(throws: SketchReader.Refused.self) { try SketchReader.read(args("code", [part("a")])) }
}

@Test func aTreePartWithABadParentHangsFromTheTop() throws {
    let s = try SketchReader.read(args("tree", [part("Top"), part("A", ["parent": .number(7)]), part("B", ["parent": .number(1)])]))
    #expect(s.parts[1].parent == 0 && s.parts[2].parent == 1)
}

@Test func theDrawingKeepsPaceWithHerVoice() {
    let p = SketchPacing(says: ["one two three four five six seven eight nine ten", "", "short"])
    #expect(p.speaking(at: 0) == nil)
    #expect(p.speaking(at: SketchPacing.lead + 0.1) == 0)
    #expect(p.starts[1] > p.starts[0] + 3)
    #expect(p.progress(0, at: p.starts[0] + p.draws[0]) == 1)
    #expect(p.progress(2, at: p.starts[1]) == 0)
    #expect(p.speaking(at: p.total + 1) == nil)
}
