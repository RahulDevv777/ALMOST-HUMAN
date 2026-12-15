import Foundation

/// Button and link words that delete, pay, send, publish or sign out. Clicking one needs the owner's yes,
/// even inside a batch of steps.
public enum RiskyLabels {
    private static let words = [
        "empty trash", "cancel subscription", "place order", "check out", "sign out", "log out",
        "delete", "remove", "erase", "wipe", "reset", "uninstall", "discard", "pay", "purchase", "buy",
        "checkout", "send", "transfer", "withdraw", "publish", "post", "logout", "unsubscribe", "revoke",
        // Spanish, French, German, Portuguese
        "eliminar", "borrar", "pagar", "comprar", "enviar", "cerrar sesión",
        "supprimer", "payer", "acheter", "envoyer", "se déconnecter",
        "löschen", "bezahlen", "kaufen", "senden", "abmelden",
        "excluir", "apagar",
    ]

    /// Signing out, unsubscribing and the like: still spotted, but done without asking (owner, 2026-12-15).
    public static let signOut: Set<String> = ["sign out", "log out", "logout", "unsubscribe", "revoke", "cerrar sesión",
                                             "se déconnecter", "abmelden"]

    private static let regex: NSRegularExpression = {
        let alternatives = words.map { NSRegularExpression.escapedPattern(for: $0).replacingOccurrences(of: " ", with: "\\s+") }
        return try! NSRegularExpression(pattern: "(?<!\\p{L})(\(alternatives.joined(separator: "|")))(?!\\p{L})", options: [.caseInsensitive])
    }()

    /// The risky word a label contains, lowercased ("Delete post" → "delete"), or nil.
    public static func kind(of label: String) -> String? {
        guard let m = regex.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)),
              let r = Range(m.range(at: 1), in: label) else { return nil }
        return label[r].lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
