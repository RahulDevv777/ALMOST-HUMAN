import AppKit
import AlmostHumanCore

/// Plays Almost Human's wake and sleep sound and taps the trackpad (felt only while a finger rests on it).
@MainActor final class Chime {
    private let wake = Chime.load("almost-human-wake"), sleep = Chime.load("almost-human-sleep")
    private let gotIt: NSSound? = {
        let s = NSSound(named: "Tink")
        s?.volume = 0.25
        return s
    }()

    private static func load(_ name: String) -> NSSound? {
        Bundle.main.url(forResource: name, withExtension: "wav").flatMap { NSSound(contentsOf: $0, byReference: true) }
    }

    func play(_ cue: Cue) {
        let haptic = NSHapticFeedbackManager.defaultPerformer
        switch cue {
        case .wake:
            sleep?.stop(); wake?.stop(); wake?.play()
            // Two quick taps: "I'm here".
            haptic.perform(.levelChange, performanceTime: .now)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { haptic.perform(.generic, performanceTime: .now) }
        case .gotIt:
            // Quiet and short, so it never talks over anything.
            gotIt?.stop(); gotIt?.play()
            haptic.perform(.alignment, performanceTime: .now)
        case .sleep:
            wake?.stop(); sleep?.stop(); sleep?.play()
            haptic.perform(.levelChange, performanceTime: .now)
        }
    }
}
