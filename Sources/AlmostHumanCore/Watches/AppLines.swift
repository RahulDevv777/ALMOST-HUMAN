import Foundation

/// Every line an app watch has ever seen in the app's window, so "new" is decided exactly, line by line, not by the
/// brain comparing two big blocks of text (which once called the owner about a months-old chat).
/// A line that was only cut off from one read and shows again is not new.
public struct AppLines: Sendable {
    private var seen: Set<String> = []
    private var looked = false
    static let most = 5000

    public init() {}

    /// The lines never seen before, in order; nil on the first look (everything there is just remembered).
    public mutating func fresh(_ lines: [String]) -> [String]? {
        let clean = lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        defer {
            seen.formUnion(clean)
            if seen.count > Self.most { seen = Set(clean) }
            looked = true
        }
        guard looked else { return nil }
        var out: [String] = []
        for l in clean where !seen.contains(l) && !out.contains(l) { out.append(l) }
        return out
    }
}
