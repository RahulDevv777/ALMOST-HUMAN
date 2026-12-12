/// App names as people say them. Some apps put invisible marks in theirs: WhatsApp's begins with U+200E,
/// so it never matched "whatsapp" (BUG-15).
enum AppName {
    static func clean(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.properties.generalCategory != .format }))
    }

    static func key(_ s: String?) -> String { clean(s ?? "").lowercased().trimmingCharacters(in: .whitespaces) }
}
