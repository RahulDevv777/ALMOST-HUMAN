import CoreGraphics
import Foundation

/// One element of an app's window, as macOS Accessibility shows it. Real windows use `AXNode`;
/// tests use fakes.
public protocol UINode: AnyObject {
    var role: String { get }
    var subrole: String? { get }
    var title: String? { get }
    /// AXDescription.
    var label: String? { get }
    var value: String? { get }
    var placeholder: String? { get }
    var enabled: Bool { get }
    /// Screen points, top-left origin.
    var frame: CGRect? { get }
    var children: [UINode] { get }
    func press() throws
    func setValue(_ s: String) throws
    func focus() throws
}

/// A control Almost Human can use, numbered in reading order.
public struct UIControl: Sendable, Equatable {
    public let id: Int
    public let role: String
    /// The words a person would use for it.
    public let text: String
    public let value: String?
    public let enabled: Bool
    public let frame: CGRect?
    public let secure: Bool
}

/// The app is running but has no window (BUG-14). Only this error lets a key press go ahead.
public struct NoWindowError: LocalizedError {
    public let app: String
    public var errorDescription: String? { "\(app) has no window open." }
}

public struct HandsError: LocalizedError {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}
