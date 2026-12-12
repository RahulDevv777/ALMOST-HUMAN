import ApplicationServices
import Foundation

/// A real window element, read through macOS Accessibility.
final class AXNode: UINode, @unchecked Sendable {
    let element: AXUIElement

    init(_ element: AXUIElement) {
        self.element = element
        AXUIElementSetMessagingTimeout(element, 0.5)
    }

    private func attr(_ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &v) == .success ? v : nil
    }

    private func string(_ name: String) -> String? {
        guard let v = attr(name) else { return nil }
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return nil
    }

    var role: String { string(kAXRoleAttribute) ?? "" }
    var subrole: String? { string(kAXSubroleAttribute) }
    var title: String? { string(kAXTitleAttribute) }
    var label: String? { string(kAXDescriptionAttribute) }
    var value: String? { string(kAXValueAttribute) }
    var placeholder: String? { string(kAXPlaceholderValueAttribute) }
    var enabled: Bool { (attr(kAXEnabledAttribute) as? Bool) ?? true }

    var frame: CGRect? {
        guard let p = attr(kAXPositionAttribute), let s = attr(kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &point)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        return CGRect(origin: point, size: size)
    }

    var children: [UINode] {
        ((attr(kAXChildrenAttribute) as? [AXUIElement]) ?? []).map(AXNode.init)
    }

    func press() throws {
        let r = AXUIElementPerformAction(element, kAXPressAction as CFString)
        if r != .success { throw HandsError("That control didn't respond to a click (\(r.rawValue)).") }
    }

    func setValue(_ s: String) throws {
        let r = AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, s as CFTypeRef)
        if r != .success { throw HandsError("That field didn't take the text (\(r.rawValue)).") }
    }

    func focus() throws {
        _ = AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
    }
}
