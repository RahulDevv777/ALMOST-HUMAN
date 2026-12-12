import Foundation

/// What is in front, as far as focus mode needs it. Never stored, never logged.
public struct FocusFront: Equatable, Sendable {
    public let app: String
    public let isBrowser: Bool
    /// The site's host, when a browser's address could be read.
    public let host: String?
    public let title: String?

    public init(app: String, isBrowser: Bool = false, host: String? = nil, title: String? = nil) {
        self.app = app; self.isBrowser = isBrowser; self.host = host; self.title = title
    }

    /// The host in a browser's address bar. nil when it holds typed words instead of an address.
    public static func host(addressBar: String) -> String? {
        let t = addressBar.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, !t.contains(" ") else { return nil }
        guard let host = URL(string: t.contains("://") ? t : "https://" + t)?.host, host.contains(".") else { return nil }
        return host
    }
}
