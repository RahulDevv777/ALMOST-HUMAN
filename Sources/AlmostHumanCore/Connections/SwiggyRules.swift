import Foundation

/// Fixed rules for ordering on Swiggy, decided by code, never by the model. The owner chose (11 Dec 2026): Almost Human may
/// place the order only after their clear yes, and only as "waiting for payment" with a UPI QR code that the owner scans
/// and pays in their own UPI app. She never uses cash on delivery and never pays.
public enum SwiggyRules {
    public static let id = "swiggy"
    /// Swiggy stays offered for this many requests after the owner names it, so "add a coke" and "yes" keep working.
    static let memory = 8
    /// Never offered.
    static let hidden: Set<String> = ["delete_address"]
    /// Draft changes that spend nothing and can be undone: no yes needed.
    static let free: Set<String> = ["update_food_cart", "flush_food_cart", "apply_food_coupon", "fetch_food_coupons",
                                    "get_payment_options", "check_payment_status"]
    static let place = "place_food_order"

    static let guide = """
     How to order on Swiggy: call get_addresses first and use the owner's saved address (ask which one if there are \
    several). Search, read the menu, and add to the cart with update_food_cart. Then call get_food_cart and read back \
    the restaurant, each item, the total and the delivery time, and ask: "Shall I place it? You'll pay by scanning a \
    QR code." Only after a clear yes, call place_food_order with paymentMethod "UPI" and generateUPIQR true; never \
    "Cash". A payment page with the QR code opens on the screen: tell the owner to scan it with their UPI app. When \
    they say they've paid, call check_payment_status, then confirm_order. Never call place_food_order twice: if it \
    failed, check get_food_orders first.
    """

    /// The extra guidance shown with an action's description, if any.
    static func note(_ action: String) -> String { ["search_restaurants", place].contains(action) ? guide : "" }

    /// What the owner is asked before an action, or nil for the usual question.
    static func question(_ action: String) -> String? {
        switch action {
        case place: "Shall I place this Swiggy order? Swiggy will show you a QR code for scanning in your UPI app. I never pay for you."
        case "confirm_order": "All paid? Shall I confirm your Swiggy order?"
        case "create_address": "Shall I save that new delivery address on Swiggy?"
        default: nil
        }
    }

    struct Refused: Error { let why: String }

    /// The arguments actually sent: an order is always UPI with a QR code, never cash, never a tap in a phone app.
    static func prepare(_ action: String, _ args: JSONValue) throws -> JSONValue {
        guard action == place else { return args }
        var o = args.objectValue ?? [:]
        if let m = o["paymentMethod"]?.stringValue, m.uppercased() != "UPI" {
            throw Refused(why: "Almost Human never orders with \(m.prefix(20)). Use paymentMethod \"UPI\" with generateUPIQR true, so the owner pays by scanning the QR code.")
        }
        o["paymentMethod"] = .string("UPI")
        o["generateUPIQR"] = .bool(true)
        o["intentApp"] = nil
        return .object(o)
    }

    /// The payment page in Swiggy's answer, only if it is on Swiggy's own address. The one named bridgeUrl comes first.
    static func payPage(in text: String) -> URL? {
        let after = text.range(of: "bridgeUrl").map { String(text[$0.upperBound...]) } ?? ""
        return links(in: after).first ?? links(in: text).first
    }

    private static func links(in text: String) -> [URL] {
        guard let re = try? NSRegularExpression(pattern: #"https://[^\s"'<>\\]+"#) else { return [] }
        return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m -> URL? in
            guard let r = Range(m.range, in: text), let u = URL(string: String(text[r])), u.scheme == "https",
                  let host = u.host?.lowercased(), ["swiggy.com", "swiggy.in"].contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { return nil }
            return u
        }
    }
}
