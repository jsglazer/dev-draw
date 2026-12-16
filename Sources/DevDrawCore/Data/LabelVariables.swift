/// The values that `%alias.name%` in a label can stand for.
public struct LabelVariables: Equatable, Sendable {
    public static let none = LabelVariables([])

    private let aliases: Set<String>
    private let values: [String: String]

    public init(_ links: [DataLink]) {
        aliases = Set(links.map(\.alias))
        var values: [String: String] = [:]
        for link in links { for (name, value) in link.values { values[link.key(name)] = DataText.singleLine(value) } }
        self.values = values
    }

    var isEmpty: Bool { aliases.isEmpty }

    public func isLinked(_ key: String) -> Bool { aliases.contains(DataNames.alias(of: key)) && DataNames.isKey(key) }
    public func value(of key: String) -> String? { values[key] }
}

public extension Drawing {
    var variables: LabelVariables { LabelVariables(data) }
}

/// A `%alias.name%` in a label. Its range counts UTF-16 units of the source and includes the percent signs.
public struct VariableReference: Equatable, Sendable {
    public let range: Range<Int>
    public let key: String
    /// Nil if the linked file has no such value.
    public let value: String?
    /// The value would make the label longer than the app can handle.
    let isTooLong: Bool

    /// What is shown. The value is literal text: it is never read as Markdown or LaTeX.
    var text: String { value ?? "[\(isTooLong ? "too long" : "missing"): \(key)]" }

    /// The value for use inside an equation. Simple numbers are set as numbers, everything else as text, so that it looks as it does in the file.
    var latex: String {
        guard let value else { return "\\textcolor{\(DrawingDefaults.missing)}{\\text{\(Self.escaped(text))}}" }
        return Self.isSimpleNumber(value) ? "{\(value)}" : "\\text{\(Self.escaped(Self.collapsed(value)))}"
    }

    /// Finds the variables in a label. Looks at every percent sign, so that another one before it does not hide a variable.
    static func find(in units: [UInt16], _ variables: LabelVariables) -> [VariableReference] {
        guard !variables.isEmpty else { return [] }
        let percent = UInt16(UInt8(ascii: "%"))
        var found: [VariableReference] = []
        var start = units.firstIndex(of: percent)
        var length = 0
        while let open = start, let close = units[(open + 1)...].firstIndex(of: percent) {
            let key = String(decoding: units[open + 1 ..< close], as: UTF16.self)
            guard !isEscaped(open, in: units), variables.isLinked(key) else { start = close; continue }
            // Many uses of a long value could freeze the app just as a very long label could.
            var value = variables.value(of: key)
            length += value?.utf16.count ?? 0
            let isTooLong = length > LabelLimits.maxLabelLength
            if isTooLong { value = nil }
            found.append(VariableReference(range: open ..< close + 1, key: key, value: value, isTooLong: isTooLong))
            start = units[(close + 1)...].firstIndex(of: percent)
        }
        return found
    }

    /// `\%` is an ordinary percent sign, both in Markdown and in LaTeX.
    private static func isEscaped(_ position: Int, in units: [UInt16]) -> Bool {
        units[..<position].reversed().prefix { $0 == Ascii.backslash }.count % 2 == 1
    }

    private static func isSimpleNumber(_ text: String) -> Bool {
        var digits = text.utf8[...]
        if digits.first == UInt8(ascii: "+") || digits.first == UInt8(ascii: "-") { digits = digits.dropFirst() }
        guard let last = digits.last, (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains(last) else { return false }
        return digits.allSatisfy { $0 == UInt8(ascii: ".") || (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains($0) }
            && digits.count { $0 == UInt8(ascii: ".") } < 2
    }

    private static func collapsed(_ text: String) -> String {
        var out = ""
        for character in text {
            if !character.isWhitespace { out.append(character) } else if out.last != " " { out += " " }
        }
        return out
    }

    /// Text inside `\text{}`. Characters with a meaning in TeX, also those that could end the equation, are shown as they are.
    private static func escaped(_ text: String) -> String {
        var out = ""
        var previous: Unicode.Scalar?
        for scalar in text.unicodeScalars {
            switch scalar {
            case "{", "}", "$", "%", "#", "&", "_": out += "\\" + String(scalar)
            case "\\", "^", "~", "`", "'", "\"": out += "{\\char\(scalar.value)}"
            // Two in a row would become a dash.
            case "-" where previous == "-": out += "{}-"
            default: out.unicodeScalars.append(scalar)
            }
            previous = scalar
        }
        return out
    }
}
