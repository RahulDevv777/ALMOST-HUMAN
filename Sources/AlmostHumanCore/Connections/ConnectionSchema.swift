import Foundation

/// Turns a service's description of an action's arguments into the plain shapes every model accepts.
/// Limits such as lengths are dropped (the service checks them). What can't be described is left out; if the
/// action needs it, the whole action is left out.
public enum ConnectionSchema {
    public static func convert(_ v: JSONValue) -> JSONSchema? {
        guard v["type"] == nil || v["type"]?.stringValue == "object" else { return nil }
        return object(v, depth: 0)
    }

    private static func object(_ v: JSONValue, depth: Int) -> JSONSchema? {
        var props: [String: JSONSchema] = [:]
        if case .object(let o)? = v["properties"] {
            for (name, p) in o { props[name] = node(p, depth: depth + 1) }
        }
        let required = (v["required"]?.arrayValue ?? []).compactMap(\.stringValue)
        guard required.allSatisfy({ props[$0] != nil }) else { return nil }
        return .object(props, required: required, depth == 0 ? nil : description(v))
    }

    private static func node(_ v: JSONValue, depth: Int) -> JSONSchema? {
        guard depth <= 5, ["$ref", "anyOf", "oneOf", "allOf"].allSatisfy({ v[$0] == nil }) else { return nil }
        var type = v["type"]?.stringValue
        if let list = v["type"]?.arrayValue {
            let real = list.compactMap(\.stringValue).filter { $0 != "null" }
            if real.count == 1 { type = real[0] }
        }
        let d = description(v)
        switch type {
        case "string":
            let values = (v["enum"]?.arrayValue ?? []).compactMap(\.stringValue)
            return .string(d, oneOf: values.isEmpty ? nil : values)
        case "integer": return .integer(d)
        case "number": return .number(d)
        case "boolean": return .boolean(d)
        case "array":
            guard let items = v["items"], let item = node(items, depth: depth + 1) else { return nil }
            return .array(of: item, d)
        case "object":
            // Every provider needs an object's fields named; a free-form one can't be offered.
            guard case .object(let props, _, _)? = object(v, depth: depth), !props.isEmpty else { return nil }
            return object(v, depth: depth)
        default: return nil
        }
    }

    private static func description(_ v: JSONValue) -> String? { v["description"]?.stringValue.map { String($0.prefix(1000)) } }
}
