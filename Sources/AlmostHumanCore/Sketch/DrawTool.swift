import Foundation

/// Almost Human's `draw` tool: she draws on her board while she explains, like a tutor at a whiteboard.
public enum DrawTool {
    /// When and how she draws, at the owner's tutor level.
    public static func rule(_ owner: String, _ level: TutorLevel = .caveman) -> String {
        "- Whenever you explain or teach anything, or \(owner) asks a doubt or \"what is…\", \"how does…\", \"why…\" (follow-up questions in a lesson too), draw it first (draw), every time: what you say must always have a drawing on the board. Then speak the drawing's say lines word for word, in order, and nothing else except at most one short question at the end; they show on the board as captions while you say them, so the words and the drawing match. A topic too big for one drawing: draw the first part, explain it, then draw the next. "
            + "Teach the idea before any setup or steps: what it is, why it exists, then how to use it. To teach a whole subject (\"teach me Python basics\"), draw a roadmap of 4 to 8 topics, starting from \"what is it\", say what they'll learn, and ask if they're ready; on yes or \"next\", teach the next topic with its own drawings and an example. "
            + level.style + " Never draw for quick answers: anything about right now (the time, the date, the day, the weather, the battery), a single fact, a number, or a yes or no gets one short spoken sentence. A bare \"what is time\" or \"what is the date\" asks for the current one, not an explanation of the idea."
    }

    public static func make(_ board: SketchShower, isQuick: @escaping @Sendable () async -> Bool = { false }) -> ToolSpec {
        ToolSpec(
            declaration: ToolDeclaration(
                name: "draw",
                description: """
                    Draw on your board, in the middle of the owner's screen, while you explain. You only say what is in the drawing; it is laid out and drawn for you in pencil, each part as you talk about it. Pick the kind that fits: flow (2-7 steps in order), cycle (3-6 steps that loop back), tree (2-10 parts: part 0 is the top, the others name their parent), compare (2-3 columns; detail = the points split by ;), sequence (1-8 messages, each label "Who → Whom: what", at most 4 who's), roadmap (3-8 topics of a lesson plan; current = the one they're on, from 0), code (code = the code, at most 16 short lines; 1-6 parts each about some lines, like "2-3", each with a detail: the plain-words note shown beside those lines), scene (1-5 things drawn as little pictures, prop from: \(Sketch.props.joined(separator: ", ")); detail = words on the arrow to the next one). Labels: a few words (at most 32 characters). say: exactly what you will say about that part, one to three short sentences; you will speak these lines word for word, in order, and they appear on the board as captions while you do. Set close to true to take the drawing away.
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
                        "prop": .string("scene only: what little picture to draw"),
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
