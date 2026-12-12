import Foundation
import Testing
@testable import AlmostHumanCore

@Test func arraySchemaAlwaysHasItems() {
    let s = JSONSchema.object(["tags": .array(of: .string())], required: ["tags"])
    #expect(s.jsonValue()["properties"]?["tags"]?["items"]?["type"] == .string("string"))
}

@Test func cleanDropsNullsAndAcceptsWholeNumbers() throws {
    let s = JSONSchema.object(["n": .integer(), "opt": .string()], required: ["n"])
    let out = try SchemaCheck.clean(try JSONValue(parsing: #"{"n":3.0,"opt":null}"#), against: s).get()
    #expect(out == .object(["n": .number(3)]))
}

@Test func cleanReportsPathedProblems() throws {
    let s = JSONSchema.object(["steps": .array(of: .object(["do": .string()], required: ["do"]))], required: ["steps", "path"])
    guard case .failure(let e) = SchemaCheck.clean(try JSONValue(parsing: #"{"steps":[{"do":1}]}"#), against: s) else {
        Issue.record("expected failure"); return
    }
    #expect(e.problems.contains("steps[0].do: expected string"))
    #expect(e.problems.contains("path: required"))
}

@Test func registryHidesUnavailableAndNamesTools() {
    let a = ToolSpec.test("alpha"), b = ToolSpec.test("beta", unavailable: "needs Screen Recording")
    let r = ToolRegistry([a, b])
    #expect(r.declarations.map(\.name) == ["alpha"])
    #expect(r.unknownToolMessage("gamma") == "There is no tool named gamma. Available tools: alpha.")
}
