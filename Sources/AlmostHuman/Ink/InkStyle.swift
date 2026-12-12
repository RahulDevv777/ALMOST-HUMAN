import SwiftUI
import AlmostHumanCore

/// Almost Human's Ink look: thin glowing lines in her persona's colour on dark glass, soft white words, one accent.
struct InkStyle {
    let accent: Color
    var ink: Color { Color(white: 0.94) }
    var dim: Color { Color(white: 0.62) }
    var faint: Color { Color(white: 1, opacity: 0.08) }
    static let stroke: CGFloat = 1.75

    static let standard = InkStyle(accent: Color(red: 0.74, green: 0.70, blue: 0.94))

    static let title = Font.system(size: 19, weight: .medium, design: .serif)
    static let label = Font.system(size: 13, weight: .regular, design: .rounded)
    static let strong = Font.system(size: 13, weight: .semibold, design: .rounded)
    static let small = Font.system(size: 10.5, weight: .semibold, design: .rounded)
    static let number = Font.system(size: 13, weight: .medium, design: .rounded).monospacedDigit()
}

extension View {
    /// The soft light around an Ink line.
    func inkGlow(_ c: Color, _ radius: CGFloat = 4) -> some View { shadow(color: c.opacity(0.75), radius: radius) }
}

/// Ease out: a stroke starts quick and settles, like a pen.
func inkEase(_ x: Double) -> Double { 1 - pow(1 - min(1, max(0, x)), 3) }
