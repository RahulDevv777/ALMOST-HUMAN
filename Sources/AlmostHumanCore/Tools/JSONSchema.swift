import Foundation

/// The subset of JSON Schema every provider accepts. An array always names its items, by construction.
/// The trailing `String?` in each case is the description.
public indirect enum JSONSchema: Sendable, Equatable {
    case string(String? = nil, oneOf: [String]? = nil)
    case integer(String? = nil)
    case number(String? = nil)
    case boolean(String? = nil)
    case array(of: JSONSchema, String? = nil)
    case object([String: JSONSchema], required: [String] = [], String? = nil)

    public func jsonValue() -> JSONValue {
        var o: [String: JSONValue] = [:]
        func describe(_ d: String?) { if let d { o["description"] = .string(d) } }
        switch self {
        case .string(let d, let values):
            o["type"] = .string("string"); describe(d)
            if let values { o["enum"] = .array(values.map(JSONValue.string)) }
        case .integer(let d): o["type"] = .string("integer"); describe(d)
        case .number(let d): o["type"] = .string("number"); describe(d)
        case .boolean(let d): o["type"] = .string("boolean"); describe(d)
        case .array(let items, let d):
            o["type"] = .string("array"); describe(d)
            o["items"] = items.jsonValue()
        case .object(let props, let required, let d):
            o["type"] = .string("object"); describe(d)
            o["properties"] = .object(props.mapValues { $0.jsonValue() })
            if !required.isEmpty { o["required"] = .array(required.map(JSONValue.string)) }
        }
        return .object(o)
    }
}

public struct SchemaError: Error, Equatable, Sendable {
    public let problems: [String]
}

/// Checks a model's tool arguments against a schema and returns a cleaned copy:
/// nulls dropped (treated as missing), unknown keys dropped, whole numbers accepted as integers.
public enum SchemaCheck {
    public static func clean(_ args: JSONValue, against schema: JSONSchema) -> Result<JSONValue, SchemaError> {
        var problems: [String] = []
        let out = check(args, schema, path: "", problems: &problems)
        return problems.isEmpty ? .success(out) : .failure(SchemaError(problems: problems))
    }

    private static func label(_ path: String) -> String { path.isEmpty ? "arguments" : path }

    private static func check(_ v: JSONValue, _ s: JSONSchema, path: String, problems: inout [String]) -> JSONValue {
        switch s {
        case .string(_, let values):
            guard case .string(let str) = v else { problems.append("\(label(path)): expected string"); return v }
            if let values, !values.contains(str) {
                problems.append("\(label(path)): must be one of \(values.joined(separator: ", "))")
            }
            return v
        case .integer:
            if v.intValue == nil { problems.append("\(label(path)): expected integer") }
            return v
        case .number:
            if v.doubleValue == nil { problems.append("\(label(path)): expected number") }
            return v
        case .boolean:
            if v.boolValue == nil { problems.append("\(label(path)): expected true or false") }
            return v
        case .array(let items, _):
            guard case .array(let a) = v else { problems.append("\(label(path)): expected a list"); return v }
            return .array(a.enumerated().map { check($1, items, path: "\(path)[\($0)]", problems: &problems) })
        case .object(let props, let required, _):
            guard case .object(let o) = v else { problems.append("\(label(path)): expected an object"); return v }
            var out: [String: JSONValue] = [:]
            for key in props.keys.sorted() {
                guard let value = o[key], value != .null else { continue }
                out[key] = check(value, props[key]!, path: path.isEmpty ? key : "\(path).\(key)", problems: &problems)
            }
            for key in required where out[key] == nil {
                problems.append("\(path.isEmpty ? key : "\(path).\(key)"): required")
            }
            return .object(out)
        }
    }
}
