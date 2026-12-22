/// Turns the contents of a `.devdraw` file into a drawing.
///
/// The app and the command-line checker both use this, so they always agree on which files can be opened.
public enum DrawingReader {
    public static let formatName = "devdraw"
    public static let formatVersion = 1

    public struct Result: Sendable {
        /// Nil if any issue is `unreadable`.
        public let drawing: Drawing?
        public let issues: [DrawingIssue]
    }

    public static func read(_ bytes: [UInt8]) -> Result {
        guard bytes.count <= DrawingLimits.maxFileSize else {
            return Result(drawing: nil, issues: [DrawingIssue(.unreadable, "The file is larger than \(DrawingLimits.maxFileSize / 1_048_576) MB.")])
        }
        let json: ParsedJSON
        do {
            json = try JSONParser.parse(bytes)
        } catch {
            return Result(drawing: nil, issues: [DrawingIssue(.unreadable, objectID: error.objectID, line: error.line, error.message)])
        }
        var issues = json.damage.map { issue(for: $0, in: json.root) }
        let drawing = drawing(json.root, &issues)
        if let drawing { issues += referenceIssues(in: drawing) }
        for index in issues.indices where issues[index].line == nil {
            issues[index].line = issues[index].objectID.flatMap { json.lines[$0] }
        }
        return Result(drawing: issues.contains { $0.severity == .unreadable } ? nil : drawing, issues: issues)
    }

    // MARK: Damaged strings

    private static func issue(for damage: StringDamage, in root: JSONValue) -> DrawingIssue {
        let fix = damage.likelyCommand.map { "For the LaTeX command \($0), write \\\($0)." }
        let advice = fix ?? "In JSON, every backslash must be written twice."
        let message = switch damage.cause {
        case .invalidEscape:
            "A backslash is not doubled. " + advice
        case .controlCharacter(0x0A):
            "The text contains a line break. \(fix.map { $0 + " " } ?? "")For a new line of text, write a list with one string per line."
        case .controlCharacter(0x09) where fix == nil:
            "The text contains a tab. Use spaces."
        case let .controlCharacter(scalar):
            "The text contains a control character (code \(scalar)). " + advice
        }
        return DrawingIssue(.unreadable, objectID: objectID(at: damage.path, in: root), line: damage.line, message)
    }

    /// The ID of the innermost object on the way to a value.
    private static func objectID(at path: [Int], in root: JSONValue) -> String? {
        var value = root
        var found: String?
        for index in path {
            if let id = value["id"]?.string { found = id }
            switch value {
            case let .object(members) where index < members.count: value = members[index].value
            case let .array(items) where index < items.count: value = items[index]
            default: return found
            }
        }
        return found
    }

    // MARK: Levels

    private static func drawing(_ root: JSONValue, _ issues: inout [DrawingIssue]) -> Drawing? {
        guard case let .object(members) = root, root["format"]?.string == formatName else {
            issues.append(DrawingIssue(
                .unreadable,
                "This is not a DevDraw drawing. The file must start with {\"format\": \"\(formatName)\", \"version\": \(formatVersion)}.",
            ))
            return nil
        }
        guard let version = root["version"]?.double, version == Double(formatVersion) else {
            let isNewer = (root["version"]?.double ?? 0) > Double(formatVersion)
            issues.append(DrawingIssue(.unreadable, isNewer ? "The file was made for a newer version of DevDraw." : "\"version\" must be \(formatVersion)."))
            return nil
        }
        var fields = FieldReader(members, ownerID: nil)
        ["format", "version", "pages"].forEach { fields.use($0) }
        defer { issues += fields.issues }
        guard let pages = fields["pages"]?.array, !pages.isEmpty else {
            fields.fail("\"pages\" is required and must be a list with at least one page.")
            return nil
        }
        let data = fields.optional("data", default: [], expecting: DataLink.expectation, DataLink.list)
        fields.add(data.flatMap(\.issues))
        let read = pages.map { page($0, &fields) }
        return Drawing(pages: read.compactMap(\.self), data: data, extra: fields.extra)
    }

    private static func page(_ value: JSONValue, _ parent: inout FieldReader) -> Page? {
        guard case let .object(members) = value else {
            parent.fail("Every page must be an object in curly brackets.")
            return nil
        }
        var fields = FieldReader(members, ownerID: nil)
        defer { parent.add(fields.issues) }
        let id = fields.requiredID()
        let name = fields.optional("name", default: nil, expecting: "text") { value -> String?? in value.string.map { .some($0) } }
        let paper = fields.optional("paper", default: nil, expecting: "a width and a height from 10 to 14400, such as [612, 792]") { value -> Paper?? in
            FieldReader.point(value, in: Paper.sizes).map { .some(Paper(width: $0.x, height: $0.y)) }
        }
        let layers = fields.optional("layers", default: [], expecting: DrawingLayer.expectation, DrawingLayer.list)
        fields.use("objects")
        var objects: [DrawingObject] = []
        switch fields["objects"] {
        case nil: break
        case let .array(items): objects = items.compactMap { object($0, &fields) }
        default: fields.fail("\"objects\" must be a list.")
        }
        guard let id else { return nil }
        return Page(id: id, name: name, paper: paper, layers: layers, objects: objects, extra: fields.extra)
    }

    fileprivate static func object(_ value: JSONValue, _ parent: inout FieldReader) -> DrawingObject? {
        guard case let .object(members) = value else {
            parent.fail("Every entry in \"objects\" must be an object in curly brackets.")
            return nil
        }
        var fields = FieldReader(members, ownerID: parent.ownerID)
        defer { parent.add(fields.issues) }
        let id = fields.requiredID()
        fields.use("type")
        let type = fields["type"]?.string
        if type == Connector.typeName { return connector(id, &fields).map(DrawingObject.connector) }
        guard let kind = type.flatMap(ShapeKind.init) else {
            let names = (ShapeKind.allCases.map(\.rawValue) + [Connector.typeName]).map { "\"\($0)\"" }.joined(separator: ", ")
            fields.fail("\"type\" is required and must be one of \(names).")
            return nil
        }
        return shape(id, kind, &fields).map(DrawingObject.shape)
    }

    private static func shape(_ id: String?, _ kind: ShapeKind, _ fields: inout FieldReader) -> DrawingShape? {
        let x = fields.requiredNumber("x", in: DrawingLimits.coordinate)
        let y = fields.requiredNumber("y", in: DrawingLimits.coordinate)
        let width = fields.requiredNumber("width", in: DrawingLimits.size)
        let height = fields.requiredNumber("height", in: DrawingLimits.size)
        guard let id, let x, let y, let width, let height else { return nil }
        var shape = DrawingShape(id: id, kind: kind, x: x, y: y, width: width, height: height)
        shape.name = fields.name()
        shape.rotation = fields.number("rotation", default: shape.rotation, in: DrawingLimits.rotation)
        if kind == .path {
            fields.use("points")
            guard let points = fields["points"].flatMap({ FieldReader.points($0, in: DrawingLimits.fraction, digits: Precision.fractions) }),
                  points.count >= 2
            else {
                fields.fail("\"points\" is required for a path and must be a list of 2 to \(DrawingLimits.maxPoints) points, each of two numbers from 0 to 1.")
                return nil
            }
            shape.points = points
            shape.isClosed = fields.flag("closed", default: false)
            shape.isSmooth = fields.flag("smooth", default: false)
            shape.mergedFrom = fields.optional("mergedFrom", default: [], expecting: "a list of the shapes that were merged, as in \"objects\"", parts)
        }
        if kind == .image {
            guard let image = fields.requiredImage() else { return nil }
            shape.image = image
            shape.fields = fields.optional("fields", default: [], expecting: ImageField.expectation, ImageField.list)
            shape.fieldValues = fields.optional(
                "fieldValues", default: [:], expecting: "the variable of each placeholder, such as {\"ip\": \"inv.nas01_ip\"}", ImageField.values,
            )
        }
        shape.fill = fields.paint("fill", default: shape.fill)
        shape.stroke = stroke(shape.stroke, &fields)
        shape.radius = fields.number("radius", default: shape.radius, in: DrawingLimits.distance)
        shape.label = label(shape.label, &fields)
        shape.verticalAlignment = fields.choice("verticalAlign", default: shape.verticalAlignment)
        shape.padding = fields.number("padding", default: shape.padding, in: DrawingLimits.distance)
        shape.group = fields.group()
        shape.layer = fields.layer()
        shape.extra = fields.extra
        return shape
    }

    private static func connector(_ id: String?, _ fields: inout FieldReader) -> Connector? {
        let from = connectorEnd("from", &fields)
        let to = connectorEnd("to", &fields)
        guard let id, let from, let to else { return nil }
        var connector = Connector(id: id, from: from, to: to)
        connector.name = fields.name()
        connector.points = fields.optional("points", default: [], expecting: "a list of points such as [[100, 50], [100, 200]]") {
            FieldReader.points($0, in: DrawingLimits.coordinate)
        }
        connector.routing = fields.choice("route", default: connector.routing)
        connector.stroke = stroke(connector.stroke, &fields)
        connector.startArrow = fields.choice("startArrow", default: connector.startArrow)
        connector.endArrow = fields.choice("endArrow", default: connector.endArrow)
        connector.jumps = fields.choice("jumps", default: connector.jumps)
        connector.label = label(connector.label, &fields)
        connector.group = fields.group()
        connector.layer = fields.layer()
        connector.extra = fields.extra
        return connector
    }

    private static func connectorEnd(_ key: String, _ parent: inout FieldReader) -> ConnectorEnd? {
        parent.use(key)
        guard case let .object(members) = parent[key] else {
            parent.fail("\"\(key)\" is required, such as {\"shape\": \"a\"} or {\"point\": [100, 50]}.")
            return nil
        }
        var fields = FieldReader(members, ownerID: parent.ownerID)
        ["shape", "at", "point"].forEach { fields.use($0) }
        let place: ConnectorEnd.Place? = switch (fields["shape"]?.string, fields["at"], fields["point"]) {
        case let (shape?, nil, nil):
            .nearestSide(of: shape)
        case let (shape?, at?, nil):
            FieldReader.point(at, in: DrawingLimits.fraction, digits: Precision.fractions).map { .fixed(on: shape, at: $0) }
        case let (nil, nil, point?) where fields["shape"] == nil:
            FieldReader.point(point, in: DrawingLimits.coordinate).map { .free($0) }
        default: nil
        }
        guard let place else {
            parent.fail("\"\(key)\" must hold a \"shape\" with an optional \"at\" of two numbers from 0 to 1, or a \"point\" of two coordinates, but not both.")
            return nil
        }
        var end = ConnectorEnd(place)
        end.extra = fields.extra
        return end
    }

    private static func stroke(_ fallback: Stroke, _ fields: inout FieldReader) -> Stroke {
        Stroke(
            color: fields.paint("stroke", default: fallback.color),
            width: fields.number("strokeWidth", default: fallback.width, in: DrawingLimits.strokeWidth),
            dash: fields.choice("dash", default: fallback.dash),
        )
    }

    private static func label(_ fallback: ObjectLabel, _ fields: inout FieldReader) -> ObjectLabel {
        let black = fallback.style.color
        let style = LabelStyle(
            font: fields
                .optional("font", default: fallback.style.font, expecting: "the name of a font, such as \"Inter\"") { $0.string.flatMap(LabelFont.init) },
            size: fields.number("fontSize", default: fallback.style.size, in: DrawingLimits.fontSize),
            alignment: fields.choice("align", default: fallback.style.alignment),
            color: fields.optional("textColor", default: black, expecting: "a colour such as \"#3366CC\"") { $0.string.flatMap(RGBA.init(hex:)) },
        )
        let text = fields.optional(
            "text", default: "", expecting: "a string, or a list with one string per line, of at most \(LabelLimits.maxLabelLength) characters",
        ) { value -> String? in
            let lines = value.array?.compactMap(\.string) ?? value.string.map { [$0] }
            guard let lines, lines.count == value.array?.count ?? 1 else { return nil }
            let text = lines.joined(separator: "\n")
            return text.utf16.count <= LabelLimits.maxLabelLength ? text : nil
        }
        return ObjectLabel(text: text, style: style)
    }
}

private extension DrawingReader {
    static func referenceIssues(in drawing: Drawing) -> [DrawingIssue] {
        var issues: [DrawingIssue] = []
        let ids = drawing.pages.map(\.id) + drawing.pages.flatMap { $0.objects.map(\.id) }
        var counts: [String: Int] = [:]
        for id in ids { counts[id, default: 0] += 1 }
        var reported: Set<String> = []
        for id in ids where reported.insert(id).inserted {
            guard let count = counts[id], count > 1 else { continue }
            issues.append(DrawingIssue(.unreadable, objectID: id, "The ID is used \(count) times. Give every page and object its own ID."))
        }
        for page in drawing.pages {
            issues += page.layerIssues
            let shapes = page.shapeIDs
            for case let .connector(connector) in page.objects {
                for target in connector.targets where !shapes.contains(target) {
                    let reason = drawing.shape(target) != nil ? "which is on another page" : "but this page has no shape with that ID"
                    issues.append(DrawingIssue(
                        .unreadable, objectID: connector.id,
                        "The connector is attached to \"\(target)\", \(reason). Use the ID of a shape on the same page, or {\"point\": [x, y]}.",
                    ))
                }
            }
        }
        return issues
    }

    /// What a merged shape was made of. Nil if anything in it cannot be used: then it stays in the file as it is.
    static func parts(_ value: JSONValue) -> [DrawingObject]? {
        guard let items = value.array else { return nil }
        var fields = FieldReader([], ownerID: nil)
        let parts = items.compactMap { object($0, &fields) }
        let shapes = Set(parts.compactMap { if case let .shape(shape) = $0 { shape.id } else { nil } })
        guard fields.issues.isEmpty, parts.count == items.count, Set(parts.map(\.id)).count == parts.count, shapes.count > 1,
              case .shape? = parts.first else { return nil }
        return parts
    }
}

extension Page {
    /// Objects on layers that are not there.
    fileprivate var layerIssues: [DrawingIssue] {
        let layers = Set(allLayers.map(\.id))
        return objects.compactMap { object in
            guard let layer = object.layer, !layers.contains(layer) else { return nil }
            return DrawingIssue(
                .error, objectID: object.id, "The page has no layer \"\(layer)\", so the object is on the lowest one. Add it to the page's \"layers\".",
            )
        }
    }

    var shapeIDs: Set<String> {
        Set(objects.compactMap { if case let .shape(shape) = $0 { shape.id } else { nil } })
    }
}

private extension DrawingLayer {
    static let expectation = "a list of layers such as {\"id\": \"notes\", \"name\": \"Notes\"}, each with an ID of its own, a name, and "
        + "true or false for \"hidden\", \"locked\" and \"print\""

    /// Nil if any of them cannot be used. Then the whole list stays in the file as it is.
    static func list(_ value: JSONValue) -> [DrawingLayer]? {
        guard let items = value.array else { return nil }
        let layers = items.compactMap { item -> DrawingLayer? in
            guard case let .object(members) = item, let id = item["id"]?.string, !id.isEmpty else { return nil }
            var fields = FieldReader(members, ownerID: nil)
            fields.use("id")
            var layer = DrawingLayer(id: id, name: fields.optional("name", default: id, expecting: "text") { $0.string })
            layer.isHidden = fields.flag("hidden", default: false)
            layer.isLocked = fields.flag("locked", default: false)
            layer.isPrinted = fields.flag("print", default: true)
            layer.extra = fields.extra
            return fields.issues.isEmpty ? layer : nil
        }
        return layers.count == items.count && Set(layers.map(\.id)).count == layers.count ? layers : nil
    }
}

extension Connector {
    /// The value of `type` for connectors. Shapes use the name of their kind.
    static let typeName = "connector"
}

private extension FieldReader {
    mutating func requiredImage() -> ShapeImage? {
        use("image")
        if let image = self["image"]?.string.flatMap(ShapeImage.init(dataURI:)) { return image }
        let megabytes = DrawingLimits.maxImageText / 1_048_576
        fail(
            "\"image\" is required for an image and must be a PNG, JPEG or GIF as a data URI, such as \"data:image/png;base64,iVBORw0…\", "
                + "of at most \(megabytes) MB.",
        )
        return nil
    }
}
