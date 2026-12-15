import Foundation

/// Almost Human's `draw` tool: she draws on her board while she explains, like a tutor at a whiteboard.
public enum DrawTool {
    /// When and how she draws, at the owner's tutor level.
    public static func rule(_ owner: String, _ level: TutorLevel = .caveman) -> String {
        "- Explain in words, the way a person talks: the key idea first, in plain short sentences, then stop; say more only if \(owner) wants it. Don't draw unless \(owner) asks to see it (\"draw it\", \"sketch\", \"diagram\", \"show me on the board\"); the board only opens when they ask. "
            + "When they ask, draw it (draw), then speak the drawing's say lines word for word, in order, and nothing else except at most one short question at the end; they show on the board as captions while you say them. "
            + "Draw the real things as little pictures with a few words under each (scene), joined by arrows, like a teacher sketching on a whiteboard; use the other kinds only when the idea really is a list of steps, a loop, a family tree, a comparison or code. "
            + "Teach the idea before any setup or steps: what it is, why it exists, then how to use it. "
            + level.style + " Never draw for quick answers: anything about right now (the time, the date, the day, the weather, the battery), a single fact, a number, or a yes or no gets one short spoken sentence. A bare \"what is time\" or \"what is the date\" asks for the current one, not an explanation of the idea."
    }

    /// `asked`: whether the owner's own words asked for a drawing (`DrawAsk`); `isQuick`: a question about right now.
    public static func make(_ board: SketchShower, asked: @escaping @Sendable () async -> Bool = { true },
                            isQuick: @escaping @Sendable () async -> Bool = { false }) -> ToolSpec {
        ToolSpec(
            declaration: ToolDeclaration(
                name: "draw",
                description: """
                    Draw on your board, in the middle of the owner's screen, when they ask to see something drawn. You only say what is in the drawing; it is laid out and drawn for you in pencil, each part as you talk about it. Pick the kind that fits: flow (2-7 steps in order), cycle (3-6 steps that loop back), tree (2-10 parts: part 0 is the top, the others name their parent), compare (2-3 columns; detail = the points split by ;), sequence (1-8 messages, each label "Who → Whom: what", at most 4 who's), roadmap (3-8 topics of a lesson plan; current = the one they're on, from 0), code (code = the code, at most 16 short lines; 1-6 parts each about some lines, like "2-3", each with a detail: the plain-words note shown beside those lines), scene (1-5 real things drawn as pictures; prop = the thing in a word or two, any everyday object, animal, place, body part, vehicle or machine; detail = words on the arrow to the next one). Labels: a few words (at most 32 characters). say: exactly what you will say about that part, one to three short sentences; you will speak these lines word for word, in order, and they appear on the board as captions while you do. Set close to true to take the drawing away.
                    """,
                parameters: .object([
                    "kind": .string("the kind of drawing", oneOf: Sketch.Kind.allCases.map(\.rawValue)),
                    "title": .string("a short title, at most 48 characters"),
                    "parts": .array(of: .object([
                        "label": .string("a few words"),
                        "say": .string("what you'll say about it"),
                        "detail": .string("flow/tree: a short note; compare: points split by ;; scene: words on the arrow to the next; code: a short note"),
                        "parent": .integer("tree only: the part it hangs from"),
                        "lines": .string("code only: the lines it is about, like 2-3"),
                        "prop": .string("scene only: what to draw, in a word or two (bicycle, tooth, rocket, coffee, plant): you have thousands of real drawings"),
                    ], required: ["label", "say"]), "the parts, in the order you'll talk about them"),
                    "code": .string("code only: the code, lines split by newlines"),
                    "current": .integer("roadmap only: the topic they're on, from 0"),
                    "close": .boolean("true to take the drawing away"),
                ], required: [])),
            classify: { _ in .observe },
            run: { a, _ in
                if a["close"]?.boolValue == true {
                    await board.close()
                    return .ok("The board is clear.")
                }
                // A question about right now never opens the board, whatever the model decided.
                if await isQuick() { return .failed("Nothing was drawn: this is a quick question. Answer it in one short sentence, without a drawing.") }
                // They didn't ask to see it: words only, whatever the model decided.
                if !(await asked()) { return .failed("Nothing was drawn: they didn't ask for a drawing. Explain it in words, short and plain.") }
                do {
                    let s = try SketchReader.read(a.objectValue ?? [:])
                    guard await board.show(s) else { return .failed("The drawing couldn't be shown. Explain it in words.") }
                    let next = s.kind == .roadmap ? " Then ask if they're ready to start." : ""
                    return .ok("The drawing is on the board. When you speak, say its lines word for word, in this order: " + s.parts.map(\.say).joined(separator: " ") + " If you made more than one drawing for this answer, say each drawing's lines in the order you made the drawings, all of them, and nothing in between." + next)
                } catch let refused as SketchReader.Refused {
                    return .failed("Nothing was drawn. \(refused.why) Fix it and draw again, or just explain in words.")
                }
            })
    }
}
