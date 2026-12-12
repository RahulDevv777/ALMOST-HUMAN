import Foundation

/// What came of asking the owner to type something.
public enum TypeBoxAnswer: Sendable, Equatable { case typed(String), cancelled, noScreen }

extension MemoryStore {
    /// What the owner typed in her box is theirs, word for word, like what they said this turn.
    public func typed(_ text: String, turn: Int) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        said[turn] = [said[turn], t].compactMap { $0 }.joined(separator: ". ")
    }
}

/// Almost Human's `type_box` tool: a small box slides out of her orb and the owner types the exact thing she needs,
/// so nothing hangs on her hearing it right.
public enum TypeBoxTool {
    public static func make(_ store: MemoryStore, ask: @escaping @Sendable (String) async -> TypeBoxAnswer) -> ToolSpec {
        ToolSpec(
            declaration: ToolDeclaration(
                name: "type_box",
                description: "Show a small box by the orb for the owner to type something exact: an email address, phone number, web address, or a spelling. Always use it to get an email address to watch, or whenever you aren't sure you heard a name, address or number right. Ask one short question, e.g. \"Type the email address to watch\". What they type is exactly right: use it as it is. Don't say anything first; the box speaks for itself.",
                parameters: .object(["question": .string("What to type, a few words")], required: ["question"])),
            timeout: .seconds(130),
            classify: { _ in .observe },
            run: { a, context in
                let q = String((a["question"]?.stringValue ?? "Type it here").prefix(80))
                switch await ask(q) {
                case .typed(let raw):
                    let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !t.isEmpty, t.count <= 300 else { return .failed("They didn't type anything. Leave it and say so briefly.") }
                    await store.typed(t, turn: context.turn)
                    return .ok("They typed: «\(t)». Use it exactly as typed.")
                case .cancelled:
                    return .failed("They didn't type anything. Leave it and say so briefly.")
                case .noScreen:
                    return .failed("No screen now (a phone call). Ask them to spell it, letter by letter.")
                }
            })
    }
}
