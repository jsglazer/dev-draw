/// A JSON value that keeps what Foundation's parser loses: the order of fields and numbers exactly as they were written.
public enum JSONValue: Equatable, Sendable {
    case null
    case bool(Bool)
    /// The number's own text, such as `0.50` or `1e-5`.
    case number(String)
    case string(String)
    case array([JSONValue])
    case object([JSONMember])

    public subscript(key: String) -> JSONValue? {
        guard case let .object(members) = self else { return nil }
        return members.first { $0.key == key }?.value
    }

    public var string: String? { if case let .string(text) = self { text } else { nil } }
    public var bool: Bool? { if case let .bool(value) = self { value } else { nil } }
    public var array: [JSONValue]? { if case let .array(items) = self { items } else { nil } }

    /// The number, or nil if it is not one or is too large to represent.
    public var double: Double? {
        guard case let .number(text) = self, let value = Double(text), value.isFinite else { return nil }
        return value
    }

    /// What the value is, for error messages.
    var kindName: String {
        switch self {
        case .null: "null"
        case .bool: "true or false"
        case .number: "a number"
        case .string: "text"
        case .array: "a list"
        case .object: "an object"
        }
    }
}

public struct JSONMember: Equatable, Sendable {
    public let key: String
    public let value: JSONValue

    public init(_ key: String, _ value: JSONValue) {
        self.key = key
        self.value = value
    }
}

extension JSONValue {
    /// The value on one line, with a space after each comma and colon.
    var compactText: String {
        switch self {
        case .null: "null"
        case let .bool(value): value ? "true" : "false"
        case let .number(text): text
        case let .string(text): Self.quoted(text)
        case let .array(items): "[" + items.map(\.compactText).joined(separator: ", ") + "]"
        case let .object(members): "{" + members.map(\.compactText).joined(separator: ", ") + "}"
        }
    }

    /// Only what JSON requires is escaped, so a file stays readable and `\frac` always appears as `\\frac`.
    static func quoted(_ text: String) -> String {
        var out = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case _ where scalar.value < 0x20:
                // Nothing in a drawing holds one of these. If one slipped in, the file must at least stay valid JSON.
                let hex = String(scalar.value, radix: 16)
                out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }
}

extension JSONMember {
    var compactText: String { JSONValue.quoted(key) + ": " + value.compactText }
}
