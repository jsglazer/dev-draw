/// The fixed precision of numbers in a file. Small enough to be invisible, coarse enough to keep rounding noise out of diffs.
enum Precision {
    static let points = 2
    static let fractions = 4

    static func scale(_ digits: Int) -> Double { digits == points ? 100 : 10000 }

    static func round(_ value: Double, _ digits: Int = points) -> Double {
        let rounded = (value * scale(digits)).rounded() / scale(digits)
        return rounded == 0 ? 0 : rounded // no negative zero
    }

    /// The shortest text for a number that has already been rounded. Every value is within `DrawingLimits`, so it fits an integer.
    static func text(_ value: Double, _ digits: Int = points) -> String {
        let units = Int((value * scale(digits)).rounded())
        let whole = abs(units) / Int(scale(digits))
        let fraction = abs(units) % Int(scale(digits))
        var out = (units < 0 ? "-" : "") + String(whole)
        guard fraction > 0 else { return out }
        let decimals = String(fraction)
        out += "." + String(repeating: "0", count: digits - decimals.count) + decimals
        while out.hasSuffix("0") { out.removeLast() }
        return out
    }
}

extension RGBA {
    /// `#RRGGBB` or `#RRGGBBAA`.
    init?(hex: String) {
        let digits = Array(hex.utf8.dropFirst())
        guard hex.hasPrefix("#"), digits.count == 6 || digits.count == 8 else { return nil }
        let pairs = stride(from: 0, to: digits.count, by: 2).compactMap { start -> Double? in
            let pair = digits[start ..< start + 2]
            guard pair.allSatisfy({ Character(Unicode.Scalar($0)).isHexDigit }) else { return nil }
            return UInt8(String(decoding: pair, as: UTF8.self), radix: 16).map { Double($0) / 255 }
        }
        guard pairs.count == digits.count / 2 else { return nil }
        self.init(red: pairs[0], green: pairs[1], blue: pairs[2], alpha: pairs.count == 4 ? pairs[3] : 1)
    }

    var hex: String {
        func pair(_ component: Double) -> String {
            let byte = Int((min(1, max(0, component)) * 255).rounded())
            return (byte < 16 ? "0" : "") + String(byte, radix: 16, uppercase: true)
        }
        return "#" + pair(red) + pair(green) + pair(blue) + (pair(alpha) == "FF" ? "" : pair(alpha))
    }
}

/// Reads the fields of one object and remembers which ones it used. What is left over is kept as `extra`.
struct FieldReader {
    /// The ID that errors name. For a part of an object, it is the ID of the whole.
    var ownerID: String?
    private let members: [JSONMember]
    private var used: Set<String> = []
    private(set) var issues: [DrawingIssue] = []

    init(_ members: [JSONMember], ownerID: String?) {
        self.members = members
        self.ownerID = ownerID
    }

    /// Fields that are unknown, or that are known but hold something unusable.
    var extra: [JSONMember] { members.filter { !used.contains($0.key) } }

    subscript(key: String) -> JSONValue? { members.first { $0.key == key }?.value }

    mutating func use(_ key: String) { used.insert(key) }

    /// Reports a problem that keeps the file from opening.
    mutating func fail(_ message: String) { issues.append(DrawingIssue(.unreadable, objectID: ownerID, message)) }

    mutating func add(_ found: [DrawingIssue]) { issues += found }

    /// Reads a field that may be left out. A value of the wrong kind is reported, and left in `extra` so that saving keeps it.
    mutating func optional<Value>(_ key: String, default fallback: Value, expecting what: String, _ convert: (JSONValue) -> Value?) -> Value {
        guard let found = self[key] else { return fallback }
        guard let value = convert(found) else {
            issues.append(DrawingIssue(.error, objectID: ownerID, "\"\(key)\" must be \(what). The default is used until this is fixed."))
            return fallback
        }
        use(key)
        return value
    }

    mutating func number(_ key: String, default fallback: Double, in range: ClosedRange<Double>) -> Double {
        optional(key, default: fallback, expecting: Self.describe(range)) { Self.number($0, in: range) }
    }

    mutating func choice<Value: RawRepresentable & CaseIterable>(_ key: String, default fallback: Value) -> Value where Value.RawValue == String {
        let names = Value.allCases.map { "\"\($0.rawValue)\"" }.joined(separator: ", ")
        return optional(key, default: fallback, expecting: "one of \(names)") { $0.string.flatMap(Value.init) }
    }

    mutating func flag(_ key: String, default fallback: Bool) -> Bool { optional(key, default: fallback, expecting: "true or false") { $0.bool } }

    /// The name of an object, or nil if it has none.
    mutating func name() -> String? {
        optional("name", default: nil, expecting: "a text of at most \(DrawingLimits.maxName) characters") { value -> String?? in
            value.string.flatMap { $0.isEmpty || $0.utf16.count > DrawingLimits.maxName ? nil : .some($0) }
        }
    }

    /// The name of a group, or nil if the object is in none.
    mutating func group() -> String? {
        optional("group", default: nil, expecting: "a name in quotes") { value -> String?? in value.string.flatMap { $0.isEmpty ? nil : .some($0) } }
    }

    /// The ID of a layer, or nil if the object names none.
    mutating func layer() -> String? {
        optional("layer", default: nil, expecting: "the ID of a layer in quotes") { value -> String?? in value.string.flatMap { $0.isEmpty ? nil : .some($0) } }
    }

    /// A colour, or nil for "none".
    mutating func paint(_ key: String, default fallback: RGBA?) -> RGBA? {
        optional(key, default: fallback, expecting: "a colour such as \"#3366CC\" or \"#3366CC80\", or \"none\"") { value -> RGBA?? in
            guard let text = value.string else { return nil }
            return text == "none" ? .some(nil) : RGBA(hex: text).map { .some($0) }
        }
    }

    mutating func requiredNumber(_ key: String, in range: ClosedRange<Double>) -> Double? {
        use(key)
        guard let value = self[key].flatMap({ Self.number($0, in: range) }) else {
            fail("\"\(key)\" is required and must be \(Self.describe(range)).")
            return nil
        }
        return value
    }

    mutating func requiredID() -> String? {
        use("id")
        guard let id = self["id"]?.string, !id.isEmpty else {
            fail("An \"id\" is required. Give every page and object its own short name, in quotes.")
            return nil
        }
        ownerID = id
        return id
    }

    static func number(_ value: JSONValue, in range: ClosedRange<Double>, digits: Int = Precision.points) -> Double? {
        guard let number = value.double else { return nil }
        let rounded = Precision.round(number, digits)
        return range.contains(rounded) ? rounded : nil
    }

    static func point(_ value: JSONValue, in range: ClosedRange<Double>, digits: Int = Precision.points) -> DrawingPoint? {
        guard let parts = value.array, parts.count == 2,
              let x = number(parts[0], in: range, digits: digits), let y = number(parts[1], in: range, digits: digits) else { return nil }
        return DrawingPoint(x: x, y: y)
    }

    static func points(_ value: JSONValue, in range: ClosedRange<Double>, digits: Int = Precision.points) -> [DrawingPoint]? {
        guard let items = value.array, items.count <= DrawingLimits.maxPoints else { return nil }
        let points = items.compactMap { point($0, in: range, digits: digits) }
        return points.count == items.count ? points : nil
    }

    static func describe(_ range: ClosedRange<Double>) -> String {
        "a number from \(Precision.text(range.lowerBound)) to \(Precision.text(range.upperBound))"
    }
}

/// Collects the fields of one object in their fixed order.
struct FieldWriter {
    private(set) var members: [JSONMember] = []

    mutating func add(_ key: String, _ value: JSONValue) { members.append(JSONMember(key, value)) }
    mutating func add(_ key: String, _ value: Double) { add(key, .number(Precision.text(value))) }

    mutating func add(_ key: String, _ value: Double, unless fallback: Double) {
        if value != fallback { add(key, value) }
    }

    mutating func addFlag(_ key: String, _ value: Bool) {
        if value { add(key, .bool(true)) }
    }

    mutating func add<Value: RawRepresentable & Equatable>(_ key: String, _ value: Value, unless fallback: Value) where Value.RawValue == String {
        if value != fallback { add(key, .string(value.rawValue)) }
    }

    mutating func addPaint(_ key: String, _ color: RGBA?, unless fallback: RGBA?) {
        if color?.hex != fallback?.hex { add(key, .string(color?.hex ?? "none")) }
    }

    /// Adds what the app did not understand. A field the app has since written itself replaces the old one.
    mutating func add(extra: [JSONMember]) {
        let written = Set(members.map(\.key))
        members += extra.filter { !written.contains($0.key) }
    }
}
