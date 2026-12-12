import Foundation

public struct KeyEvent: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// A modifier changed. `rightShiftDown`: whether right Shift is down after the change.
        case flags(keyCode: UInt16, rightShiftDown: Bool)
        case keyDown
    }
    public let kind: Kind
    public let time: TimeInterval
    public init(kind: Kind, time: TimeInterval) { self.kind = kind; self.time = time }
}

/// Spots a tap of right Shift on its own: pressed and released quickly, with no other key or modifier
/// in between. Typing capitals never counts.
public struct RightShiftTap: Sendable {
    public static let keyCode: UInt16 = 60
    private let maxHold: TimeInterval
    private var pressedAt: TimeInterval?
    private var spoiled = false

    public init(maxHold: TimeInterval = 0.35) { self.maxHold = maxHold }

    public mutating func feed(_ e: KeyEvent) -> Bool {
        switch e.kind {
        case .keyDown:
            if pressedAt != nil { spoiled = true }
            return false
        case .flags(let code, let rightDown):
            guard code == Self.keyCode else {
                if pressedAt != nil { spoiled = true }
                return false
            }
            if rightDown {
                pressedAt = e.time; spoiled = false
                return false
            }
            defer { pressedAt = nil; spoiled = false }
            guard let start = pressedAt, !spoiled else { return false }
            return e.time - start <= maxHold
        }
    }
}
