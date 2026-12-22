/// Turns a drawing into the contents of its file.
///
/// The same drawing always gives the same bytes: fields have a fixed order, values that equal their default are left out, and each object starts on a
/// line of its own. So changing one object changes only the lines of that object.
public enum DrawingWriter {
    public static func write(_ drawing: Drawing) -> [UInt8] {
        var fields = FieldWriter()
        fields.add("format", .string(DrawingReader.formatName))
        fields.add("version", .number(String(DrawingReader.formatVersion)))
        fields.add(extra: drawing.extra.filter { drawing.data.isEmpty || $0.key != "data" })
        var out = "{\n"
        for member in fields.members { out += "  " + member.compactText + ",\n" }
        if !drawing.data.isEmpty { out += "  \"data\": [\n" + drawing.data.map { $0.text(indent: "    ") }.joined(separator: ",\n") + "\n  ],\n" }
        out += "  \"pages\": [\n"
        out += drawing.pages.map(text).joined(separator: ",\n")
        out += "\n  ]\n}\n"
        return Array(out.utf8)
    }

    private static func text(_ page: Page) -> String {
        var fields = FieldWriter()
        fields.add("id", .string(page.id))
        if let name = page.name { fields.add("name", .string(name)) }
        if let paper = page.paper { fields.add("paper", value(of: DrawingPoint(x: paper.width, y: paper.height))) }
        if !page.layers.isEmpty { fields.add("layers", .array(page.layers.map(value))) }
        fields.add(extra: page.extra)
        var out = "    {\n"
        for member in fields.members { out += "      " + member.compactText + ",\n" }
        guard !page.objects.isEmpty else { return out + "      \"objects\": []\n    }" }
        out += "      \"objects\": [\n"
        out += page.objects.map(text).joined(separator: ",\n")
        return out + "\n      ]\n    }"
    }

    private static func value(of layer: DrawingLayer) -> JSONValue {
        var fields = FieldWriter()
        fields.add("id", .string(layer.id))
        fields.add("name", .string(layer.name))
        fields.addFlag("hidden", layer.isHidden)
        fields.addFlag("locked", layer.isLocked)
        if !layer.isPrinted { fields.add("print", .bool(false)) }
        fields.add(extra: layer.extra)
        return .object(fields.members)
    }

    /// One line for the object, and one more for each line of its text if it has several.
    private static func text(_ object: DrawingObject) -> String {
        let members = switch object {
        case let .shape(shape): members(of: shape)
        case let .connector(connector): members(of: connector)
        }
        let indent = "        "
        let lines = object.label.text.split(separator: "\n", omittingEmptySubsequences: false)
        let head = indent + "{" + members.map(\.compactText).joined(separator: ", ")
        guard !object.label.text.isEmpty else { return head + "}" }
        guard lines.count > 1 else { return head + ", \"text\": " + JSONValue.quoted(object.label.text) + "}" }
        let quoted = lines.map { indent + "  " + JSONValue.quoted(String($0)) }
        return head + ", \"text\": [\n" + quoted.joined(separator: ",\n") + "\n" + indent + "]}"
    }

    /// An object inside another one, all on the line of that one.
    private static func part(_ object: DrawingObject) -> [JSONMember] {
        let members = switch object {
        case let .shape(shape): members(of: shape)
        case let .connector(connector): members(of: connector)
        }
        let lines = object.label.text.split(separator: "\n", omittingEmptySubsequences: false).map { JSONValue.string(String($0)) }
        return members + (object.label.text.isEmpty ? [] : [JSONMember("text", lines.count == 1 ? lines[0] : .array(lines))])
    }

    // MARK: Fields, in file order. The text comes last, after unknown fields.

    private static func members(of shape: DrawingShape) -> [JSONMember] {
        let standard = DrawingShape(id: shape.id, kind: shape.kind, x: 0, y: 0, width: 0, height: 0)
        var fields = FieldWriter()
        fields.add("id", .string(shape.id))
        fields.add("type", .string(shape.kind.rawValue))
        if let name = shape.name { fields.add("name", .string(name)) }
        fields.add("x", shape.x)
        fields.add("y", shape.y)
        fields.add("width", shape.width)
        fields.add("height", shape.height)
        fields.add("rotation", shape.rotation, unless: standard.rotation)
        if shape.kind == .path {
            fields.add("points", .array(shape.points.map { value(of: $0, digits: Precision.fractions) }))
            fields.addFlag("closed", shape.isClosed)
            fields.addFlag("smooth", shape.isSmooth)
            if !shape.mergedFrom.isEmpty { fields.add("mergedFrom", .array(shape.mergedFrom.map { .object(part($0)) })) }
        }
        if let image = shape.image { fields.add("image", .string(image.dataURI)) }
        if !shape.fields.isEmpty { fields.add("fields", .array(shape.fields.map(\.json))) }
        if !shape.fieldValues.isEmpty {
            let values = shape.fieldValues.sorted { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }
            fields.add("fieldValues", .object(values.map { JSONMember($0.key, .string($0.value)) }))
        }
        fields.addPaint("fill", shape.fill, unless: standard.fill)
        add(shape.stroke, unless: standard.stroke, to: &fields)
        fields.add("radius", shape.radius, unless: standard.radius)
        add(shape.label.style, unless: standard.label.style, to: &fields)
        fields.add("verticalAlign", shape.verticalAlignment, unless: standard.verticalAlignment)
        fields.add("padding", shape.padding, unless: standard.padding)
        if let group = shape.group { fields.add("group", .string(group)) }
        if let layer = shape.layer { fields.add("layer", .string(layer)) }
        fields.add(extra: shape.extra.filter { shape.label.text.isEmpty || $0.key != "text" })
        return fields.members
    }

    private static func members(of connector: Connector) -> [JSONMember] {
        let standard = Connector(id: connector.id, from: connector.from, to: connector.to)
        var fields = FieldWriter()
        fields.add("id", .string(connector.id))
        fields.add("type", .string(Connector.typeName))
        if let name = connector.name { fields.add("name", .string(name)) }
        fields.add("from", value(of: connector.from))
        fields.add("to", value(of: connector.to))
        if !connector.points.isEmpty { fields.add("points", .array(connector.points.map { value(of: $0) })) }
        fields.add("route", connector.routing, unless: standard.routing)
        add(connector.stroke, unless: standard.stroke, to: &fields)
        fields.add("startArrow", connector.startArrow, unless: standard.startArrow)
        fields.add("endArrow", connector.endArrow, unless: standard.endArrow)
        fields.add("jumps", connector.jumps, unless: standard.jumps)
        add(connector.label.style, unless: standard.label.style, to: &fields)
        if let group = connector.group { fields.add("group", .string(group)) }
        if let layer = connector.layer { fields.add("layer", .string(layer)) }
        fields.add(extra: connector.extra.filter { connector.label.text.isEmpty || $0.key != "text" })
        return fields.members
    }

    private static func add(_ stroke: Stroke, unless standard: Stroke, to fields: inout FieldWriter) {
        fields.addPaint("stroke", stroke.color, unless: standard.color)
        fields.add("strokeWidth", stroke.width, unless: standard.width)
        fields.add("dash", stroke.dash, unless: standard.dash)
    }

    private static func add(_ style: LabelStyle, unless standard: LabelStyle, to fields: inout FieldWriter) {
        fields.add("font", style.font, unless: standard.font)
        fields.add("fontSize", style.size, unless: standard.size)
        fields.add("align", style.alignment, unless: standard.alignment)
        fields.addPaint("textColor", style.color, unless: standard.color)
    }

    private static func value(of end: ConnectorEnd) -> JSONValue {
        var fields = FieldWriter()
        switch end.place {
        case let .nearestSide(shape):
            fields.add("shape", .string(shape))
        case let .fixed(shape, at):
            fields.add("shape", .string(shape))
            fields.add("at", value(of: at, digits: Precision.fractions))
        case let .free(point):
            fields.add("point", value(of: point))
        }
        fields.add(extra: end.extra)
        return .object(fields.members)
    }

    private static func value(of point: DrawingPoint, digits: Int = Precision.points) -> JSONValue {
        .array([.number(Precision.text(point.x, digits)), .number(Precision.text(point.y, digits))])
    }
}
