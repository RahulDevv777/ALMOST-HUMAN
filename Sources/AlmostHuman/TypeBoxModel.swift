import AppKit
import AlmostHumanCore

/// The box that slides out of the orb for the owner to type something exact. One at a time; gone after 2 minutes.
@MainActor
final class TypeBoxModel: ObservableObject {
    @Published private(set) var question: String?
    @Published var text = ""
    private var waiting: CheckedContinuation<TypeBoxAnswer, Never>?
    private var asked = 0

    func ask(_ q: String) async -> TypeBoxAnswer {
        finish(.cancelled)
        asked += 1
        let id = asked
        text = ""
        question = q
        NSSound.beep()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(120))
            if let self, self.asked == id { self.finish(.cancelled) }
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { c in waiting = c }
        } onCancel: {
            Task { @MainActor [weak self] in if self?.asked == id { self?.finish(.cancelled) } }
        }
    }

    func done() { finish(.typed(text)) }
    func cancel() { finish(.cancelled) }

    private func finish(_ a: TypeBoxAnswer) {
        question = nil
        text = ""
        waiting?.resume(returning: a)
        waiting = nil
    }
}
