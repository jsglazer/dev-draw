import Foundation

/// A text at a fixed spot on a picture, with placeholders such as `{{ip}}` that values from a data file take the place of.
public struct ImageField: Equatable, Sendable {
    /// What is drawn, such as `IP: {{ip}}`. Everything outside the placeholders is literal text.
    public var text: String
    /// Where the baseline starts, ends or has its middle, depending on the alignment, as fractions of the picture.
    public var place: DrawingPoint
    /// The size of the font as a fraction of the picture's height, so the text grows with the picture.
    public var size: Double
    public var alignment: HorizontalAlignment
    public var color: RGBA
    public var isBold: Bool

    public static let sizes = 0.005 ... 1.0

    public init(
        text: String, place: DrawingPoint, size: Double = 0.1, alignment: HorizontalAlignment = .center, color: RGBA = .black, isBold: Bool = false,
    ) {
        self.text = text
        self.place = DrawingPoint(x: Self.fraction(place.x), y: Self.fraction(place.y))
        self.size = Precision.round(min(Self.sizes.upperBound, max(Self.sizes.lowerBound, size)), Precision.fractions)
        self.alignment = alignment
        self.color = color
        self.isBold = isBold
    }

    private static func fraction(_ value: Double) -> Double { Precision.round(min(1, max(0, value.isFinite ? value : 0)), Precision.fractions) }

    /// The names of the placeholders, each once, in order.
    public var names: [String] { Self.names(in: text) }

    static func names(in text: String) -> [String] {
        var found: [String] = []
        for case let .name(name) in parts(of: text) where !found.contains(name) { found.append(name) }
        return found
    }

    private enum Part { case literal(String), name(String) }

    private static func parts(of text: String) -> [Part] {
        var parts: [Part] = [], rest = Substring(text)
        while let open = rest.range(of: "{{"), let close = rest[open.upperBound...].range(of: "}}") {
            let name = rest[open.upperBound ..< close.lowerBound].trimmingCharacters(in: .whitespaces)
            if name.isEmpty || name.contains("{") {
                parts.append(.literal(String(rest[..<open.upperBound])))
                rest = rest[open.upperBound...]
                continue
            }
            parts += [.literal(String(rest[..<open.lowerBound])), .name(name)]
            rest = rest[close.upperBound...]
        }
        return parts + [.literal(String(rest))]
    }

    /// The text as the source of a label. A placeholder becomes the variable that is its value, or stays as it is without one.
    /// - Parameter values: the keys of variables, such as `inv.nas01_ip`, by the name of the placeholder.
    public func source(_ values: [String: String]) -> String {
        let text = Self.parts(of: text).map { part in
            switch part {
            case let .literal(text): Self.escaped(text)
            case let .name(name): values[name].map { "%\($0)%" } ?? Self.escaped("{{\(name)}}")
            }
        }.joined().trimmingCharacters(in: .whitespaces)
        return isBold && !text.isEmpty ? "**\(text)**" : text
    }

    /// Text that Markdown and LaTeX leave alone.
    private static func escaped(_ text: String) -> String {
        var out = ""
        for scalar in DataText.singleLine(text).unicodeScalars {
            if scalar.isASCII, scalar.properties.generalCategory != .decimalNumber, !scalar.properties.isAlphabetic, scalar != " " { out += "\\" }
            out.unicodeScalars.append(scalar)
        }
        return out
    }
}

public extension DrawingShape {
    /// The names of all placeholders on the picture, each once.
    var fieldNames: [String] {
        var found: [String] = []
        for name in fields.flatMap(\.names) where !found.contains(name) { found.append(name) }
        return found
    }

    /// The label that draws a field at the size the picture has now. The font is that of the shape.
    func label(for field: ImageField) -> ObjectLabel {
        let size = min(DrawingLimits.fontSize.upperBound, max(DrawingLimits.fontSize.lowerBound, field.size * height))
        return ObjectLabel(text: field.source(fieldValues), style: LabelStyle(font: label.style.font, size: size, color: field.color))
    }
}

// MARK: In files

extension ImageField {
    static let expectation = "a list of texts on the picture, such as {\"text\": \"{{ip}}\", \"at\": [0.5, 0.9], \"size\": 0.1}"

    /// Nil if any of them cannot be used.
    static func list(_ value: JSONValue) -> [ImageField]? {
        guard let items = value.array, items.count <= DrawingLimits.maxFields else { return nil }
        let fields = items.compactMap(ImageField.init)
        return fields.count == items.count ? fields : nil
    }

    private init?(_ value: JSONValue) {
        guard case let .object(members) = value, let text = value["text"]?.string, !text.isEmpty, text.utf16.count <= LabelLimits.maxLabelLength,
              let place = value["at"].flatMap({ FieldReader.point($0, in: DrawingLimits.fraction, digits: Precision.fractions) }) else { return nil }
        var fields = FieldReader(members, ownerID: nil)
        let size = fields.optional("size", default: 0.1, expecting: "") { FieldReader.number($0, in: Self.sizes, digits: Precision.fractions) }
        let alignment = fields.choice("align", default: HorizontalAlignment.center)
        let color = fields.optional("color", default: RGBA.black, expecting: "") { $0.string.flatMap(RGBA.init(hex:)) }
        let isBold = fields.flag("bold", default: false)
        guard fields.issues.isEmpty else { return nil }
        self.init(text: text, place: place, size: size, alignment: alignment, color: color, isBold: isBold)
    }

    var json: JSONValue {
        var fields = FieldWriter()
        fields.add("text", .string(text))
        fields.add("at", .array([.number(Precision.text(place.x, Precision.fractions)), .number(Precision.text(place.y, Precision.fractions))]))
        fields.add("size", .number(Precision.text(size, Precision.fractions)))
        fields.add("align", alignment, unless: .center)
        fields.addPaint("color", color, unless: .black)
        fields.addFlag("bold", isBold)
        return .object(fields.members)
    }

    /// The values of a picture's placeholders. Nil if any of them is not the key of a variable.
    static func values(_ value: JSONValue) -> [String: String]? {
        guard case let .object(members) = value else { return nil }
        var values: [String: String] = [:]
        for member in members {
            guard let key = member.value.string, DataNames.isKey(key), !member.key.isEmpty else { return nil }
            values[member.key] = key
        }
        return values
    }
}

/// The small file beside a picture in the image library that lists the fields added in the app.
public enum ImageFieldFile {
    /// Nil if the file is not such a list.
    public static func read(_ bytes: some Sequence<UInt8>) -> [ImageField]? {
        (try? JSONParser.parse(Array(bytes)))?.root["fields"].flatMap(ImageField.list)
    }

    public static func write(_ fields: [ImageField]) -> [UInt8] {
        let lines = fields.map { "    " + $0.json.compactText }.joined(separator: ",\n")
        return Array("{\n  \"fields\": [\n\(lines)\n  ]\n}\n".utf8)
    }
}
