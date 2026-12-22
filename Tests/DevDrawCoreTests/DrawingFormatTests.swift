// Written out in the format of the files, one object per line.
// swiftlint:disable line_length
@testable import DevDrawCore
import Foundation
import Testing

/// Short ways to write drawings in tests.
enum Make {
    static func file(_ objects: String, pageExtra: String = "", extra: String = "") -> [UInt8] {
        Array("{\"format\": \"devdraw\", \"version\": 1, \(extra)\"pages\": [{\"id\": \"p\", \(pageExtra)\"objects\": [\(objects)]}]}".utf8)
    }

    static func box(_ id: String, _ more: String = "") -> String {
        "{\"id\": \"\(id)\", \"type\": \"rectangle\", \"x\": 0, \"y\": 0, \"width\": 100, \"height\": 50\(more.isEmpty ? "" : ", " + more)}"
    }

    /// A closed polygon with these corners.
    static func path(_ id: String, _ corners: [(Double, Double)]) -> String {
        let x = corners.map(\.0).min() ?? 0, y = corners.map(\.1).min() ?? 0
        let width = (corners.map(\.0).max() ?? 0) - x, height = (corners.map(\.1).max() ?? 0) - y
        let points = corners.map { "[\(($0.0 - x) / width), \(($0.1 - y) / height)]" }.joined(separator: ", ")
        return "{\"id\": \"\(id)\", \"type\": \"path\", \"x\": \(x), \"y\": \(y), \"width\": \(width), \"height\": \(height), "
            + "\"closed\": true, \"points\": [\(points)]}"
    }

    static func link(_ id: String, _ from: String, _ to: String) -> String {
        "{\"id\": \"\(id)\", \"type\": \"connector\", \"from\": \(from), \"to\": \(to)}"
    }

    static func drawing(_ objects: String) throws -> Drawing { try #require(DrawingReader.read(file(objects)).drawing) }
}

struct DrawingFormatTests {
    /// Uses every field, with values that differ from the defaults, and unknown fields at every level.
    static let canonical = #"""
    {
      "format": "devdraw",
      "version": 1,
      "future": {"a": [1, 0.50, 1e-5], "b": null},
      "pages": [
        {
          "id": "one",
          "name": "First \"page\"",
          "paper": [612, 1008.5],
          "layers": [{"id": "base", "name": "Base", "locked": true}, {"id": "top", "name": "Notes", "hidden": true, "print": false, "tint": "red"}],
          "grid": 10,
          "objects": [
            {"id": "a", "type": "rectangle", "name": "Router 1", "x": -10.25, "y": 0, "width": 100, "height": 50.5, "rotation": -15, "fill": "#E3F0FF80", "stroke": "none", "strokeWidth": 3, "dash": "dotted", "radius": 8, "font": "STIX Two Text", "fontSize": 18.5, "align": "right", "textColor": "#112233", "verticalAlign": "bottom", "padding": 0, "group": "g", "layer": "top", "tags": ["x"], "text": [
              "Let $\\frac{a}{b}$",
              "",
              "  - é 😀 \"quoted\""
            ]},
            {"id": "b", "type": "text", "x": 1, "y": 2, "width": 3, "height": 4, "fill": "#FFFFFF", "stroke": "#596678", "align": "center", "verticalAlign": "middle", "padding": 10, "text": "one line"},
            {"id": "c", "type": "connector", "name": "Cable", "from": {"shape": "a", "at": [1, 0.3333], "note": true}, "to": {"point": [5, -6.75]}, "points": [[1, 2], [3.5, 4]], "route": "curved", "stroke": "#FF0000", "strokeWidth": 0, "dash": "dashed", "startArrow": "arrow", "endArrow": "none", "jumps": "gap", "font": "JetBrains Mono", "fontSize": 9, "align": "left", "textColor": "#00000080", "group": "g", "layer": "base", "future": 1, "text": "label"},
            {"id": "e", "type": "path", "x": 0, "y": 0, "width": 30, "height": 40, "points": [[0, 0], [0.3333, 1], [1, 0.5]], "closed": true, "smooth": true, "mergedFrom": [{"id": "e", "type": "rectangle", "x": 0, "y": 0, "width": 30, "height": 20, "text": ["two", "lines"]}, {"id": "f", "type": "ellipse", "x": 0, "y": 20, "width": 30, "height": 20, "text": "one"}, {"id": "h", "type": "connector", "from": {"shape": "f"}, "to": {"shape": "b"}}], "fill": "#FFFFFF"},
            {"id": "g", "type": "image", "x": 5, "y": 6, "width": 2, "height": 2, "image": "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg==", "fields": [{"text": "IP: {{ip}}", "at": [0.5, 0.875], "size": 0.12, "align": "left", "color": "#FF0000", "bold": true}, {"text": "{{name}}", "at": [0, 1], "size": 0.1}], "fieldValues": {"ip": "inv.nas01_ip"}, "fill": "#FFFFFF"},
            {"id": "d", "type": "connector", "from": {"shape": "a"}, "to": {"shape": "b"}}
          ]
        },
        {
          "id": "two",
          "objects": []
        }
      ]
    }

    """#

    @Test func aCanonicalFileKeepsItsBytes() throws {
        let result = DrawingReader.read(Array(Self.canonical.utf8))
        #expect(result.issues == [])
        #expect(try String(decoding: DrawingWriter.write(#require(result.drawing)), as: UTF8.self) == Self.canonical)
    }

    @Test func writingIsStableForAnyInput() throws {
        let messy = Make.file(
            Make.box("a", ##""fill": "#ffffff", "strokeWidth": 1.5, "rotation": 0.001, "radius": 3.14159, "text": ["one"], "y2": 1"##),
            extra: "\"k\": 1,",
        )
        let first = try DrawingWriter.write(#require(DrawingReader.read(messy).drawing))
        let second = try DrawingWriter.write(#require(DrawingReader.read(first).drawing))
        #expect(first == second)
        let text = String(decoding: first, as: UTF8.self)
        #expect(text.contains(#""height": 50, "radius": 3.14, "y2": 1, "text": "one"}"#))
        #expect(text.contains(#""k": 1"#))
    }

    @Test func movingOneShapeChangesOnlyItsLines() throws {
        var drawing = try #require(DrawingReader.read(Array(Self.canonical.utf8)).drawing)
        var shape = try #require(drawing.shape("a"))
        shape.x += 33.333333
        _ = try drawing.apply(.update(.shape(shape)))
        let old = Self.canonical.split(separator: "\n", omittingEmptySubsequences: false)
        let new = String(decoding: DrawingWriter.write(drawing), as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
        #expect(old.count == new.count)
        let changed = zip(old, new).filter { $0 != $1 }
        #expect(changed.count == 1)
        #expect(changed.first?.1.contains("\"id\": \"a\", \"type\": \"rectangle\", \"name\": \"Router 1\", \"x\": 23.08,") == true)
    }

    @Test func numbersAreShortAndExact() {
        let cases: [(Double, String)] = [(0, "0"), (-0.001, "0"), (1.5, "1.5"), (-0.05, "-0.05"), (100, "100"), (0.1 + 0.2, "0.3"), (-99999.99, "-99999.99")]
        for (value, text) in cases { #expect(Precision.text(Precision.round(value)) == text) }
        #expect(Precision.text(0.3333, Precision.fractions) == "0.3333")
    }

    @Test func leftOutFieldsGetTheDefaultsOfTheirKind() throws {
        let drawing = try Make.drawing(Make.box("a") + ", " + Make.box("b").replacing("rectangle", with: "text"))
        let box = try #require(drawing.shape("a")), text = try #require(drawing.shape("b"))
        #expect(box.fill?.hex == "#FFFFFF" && box.stroke.color?.hex == "#596678" && box.stroke.width == 1.5)
        #expect(box.label.style == LabelStyle(alignment: .center) && box.verticalAlignment == .middle && box.padding == 10)
        #expect(text.fill == nil && text.stroke.color == nil && text.label.style == LabelStyle() && text.verticalAlignment == .top && text.padding == 0)
    }

    @Test func anyFontNameIsKept() throws {
        let file = Make.file(Make.box("a", "\"font\": \"Courier New\", \"text\": \"x\"") + ", " + Make.box("b", "\"font\": \"Not Here\""))
        let result = DrawingReader.read(file), drawing = try #require(result.drawing)
        #expect(result.issues.isEmpty && DrawingWriter.write(drawing) == DrawingWriter
            .write(DrawingReader.read(DrawingWriter.write(drawing)).drawing ?? .blank))
        #expect(String(decoding: DrawingWriter.write(drawing), as: UTF8.self).contains("\"font\": \"Not Here\""))
        #expect(drawing.fonts == [LabelFont(rawValue: "Courier New")], "only labels with text count")
        for name in ["", " Inter", ".SF", "a\nb", String(repeating: "a", count: 101)] { #expect(LabelFont(rawValue: name) == nil) }
    }

    /// A value the app cannot use must not get lost when it saves the rest of the drawing.
    @Test func unusableOptionalValuesAreReportedAndKept() throws {
        let fields = ##""rotation": "left", "fill": "red", "stroke": "#12", "radius": -1, "dash": "wavy", "font": ".Hidden", "fontSize": 1e999, "padding": null, "text": ["a", 5]"##
        let result = DrawingReader.read(Make.file(Make.box("a", fields)))
        #expect(result.issues.count == 9)
        #expect(result.issues.allSatisfy { $0.severity == .error && $0.objectID == "a" && $0.line == 1 })
        var drawing = try #require(result.drawing)
        #expect(String(decoding: DrawingWriter.write(drawing), as: UTF8.self).contains(fields))
        // Once the user types a text, that one wins.
        var shape = try #require(drawing.shape("a"))
        shape.label.text = "new"
        _ = try drawing.apply(.update(.shape(shape)))
        let text = String(decoding: DrawingWriter.write(drawing), as: UTF8.self)
        #expect(text.contains(#""padding": null, "text": "new"}"#))
    }

    @Test(arguments: [
        ("{}", "not a DevDraw drawing"),
        ("[]", "not a DevDraw drawing"),
        (#"{"format": "devdraw", "version": 2, "pages": []}"#, "newer version"),
        (#"{"format": "devdraw", "pages": []}"#, "\"version\" must be 1"),
        (#"{"format": "devdraw", "version": 1}"#, "at least one page"),
        (#"{"format": "devdraw", "version": 1, "pages": [{}]}"#, "\"id\" is required"),
        (#"{"format": "devdraw", "version": 1, "pages": [5]}"#, "must be an object"),
    ])
    func filesThatCannotBeReadSafelyAreRefused(_ text: String, reason: String) {
        let result = DrawingReader.read(Array(text.utf8))
        #expect(result.drawing == nil)
        #expect(result.issues.contains { $0.severity == .unreadable && $0.message.contains(reason) }, "\(result.issues)")
    }

    struct Problem { let objects, id, message: String

        init(_ objects: String, _ id: String, _ message: String) { (self.objects, self.id, self.message) = (objects, id, message) }
    }

    static let problems: [Problem] = [
        Problem(Make.box("a").replacing("\"width\": 100", with: "\"width\": 0"), "a", "\"width\" is required"),
        Problem(Make.box("a").replacing("\"x\": 0, ", with: ""), "a", "\"x\" is required"),
        Problem(Make.box("a").replacing("\"y\": 0", with: "\"y\": 1e300"), "a", "\"y\" is required"),
        Problem(Make.box("a").replacing("rectangle", with: "star"), "a", "\"type\" is required"),
        Problem(Make.box("a").replacing("rectangle", with: "path"), "a", "\"points\" is required for a path"),
        Problem(Make.box("a", #""points": [[0, 0]]"#).replacing("rectangle", with: "path"), "a", "\"points\" is required for a path"),
        Problem(Make.box("a", #""points": [[0, 0], [2, 1]]"#).replacing("rectangle", with: "path"), "a", "\"points\" is required for a path"),
        Problem(Make.box("a") + ", " + Make.box("a"), "a", "used 2 times"),
        Problem(Make.box("p"), "p", "used 2 times"),
        Problem(Make.box("a") + ", " + Make.link("c", #"{"shape": "a"}"#, #"{"shape": "b"}"#), "c", "attached to \"b\""),
        Problem(Make.box("a") + ", " + Make.link("c", #"{"shape": "c"}"#, #"{"shape": "a"}"#), "c", "attached to \"c\""),
        Problem(Make.box("a") + ", " + Make.link("c", #"{"shape": "a", "point": [1, 2]}"#, #"{"shape": "a"}"#), "c", "not both"),
        Problem(Make.box("a") + ", " + Make.link("c", #"{"shape": "a", "at": [2, 0]}"#, #"{"shape": "a"}"#), "c", "0 to 1"),
        Problem(Make.box("a", #""text": "$\frac{a}{b}$""#), "a", "write \\\\frac"),
        Problem(Make.box("a", #""text": "$\sigma$""#), "a", "write \\\\sigma"),
        Problem(Make.box("a", #""text": ["ok", "$\nu$"]"#), "a", "write \\\\nu"),
        Problem(Make.box("a", #""text": "one\ntwo""#), "a", "one string per line"),
        Problem(Make.box("a", #""note": {"deep": ["\t"]}"#), "a", "contains a tab"),
    ]

    @Test(arguments: problems)
    func problemsNameTheObjectAndTheFix(_ problem: Problem) {
        let result = DrawingReader.read(Make.file(problem.objects))
        #expect(result.drawing == nil)
        #expect(result.issues.contains { $0.severity == .unreadable && $0.objectID == problem.id && $0.message.contains(problem.message) }, "\(result.issues)")
    }

    @Test func connectorsCannotReachAnotherPage() {
        let text = #"{"format": "devdraw", "version": 1, "pages": [{"id": "p", "objects": [\#(Make.box("a"))]}, {"id": "q", "objects": [\#(Make.link("c", #"{"shape": "a"}"#, #"{"point": [0, 0]}"#))]}]}"#
        #expect(DrawingReader.read(Array(text.utf8)).issues.first?.message.contains("on another page") == true)
    }

    @Test func hugeFilesAndListsEndQuickly() {
        #expect(DrawingReader.read([UInt8](repeating: 0x20, count: DrawingLimits.maxFileSize + 1)).drawing == nil)
        let boxes = (0 ..< 5000).map { Make.box("s\($0)") } + (0 ..< 5000).map { Make.link("c\($0)", "{\"shape\": \"s\($0)\"}", "{\"shape\": \"s0\"}") }
        let clock = ContinuousClock()
        let time = clock.measure { #expect(DrawingReader.read(Make.file(boxes.joined(separator: ","))).drawing?.pages[0].objects.count == 10000) }
        #expect(time < .seconds(10))
    }
}

/// `Docs/` is what an AI works from, so it must say exactly what the code does.
struct FormatDocumentationTests {
    private static let docs = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Docs")

    private func text(_ name: String) throws -> String { try String(contentsOf: Self.docs.appending(path: name), encoding: .utf8) }

    private func schema() throws -> JSONValue { try JSONParser.parse(Array(text("devdraw.schema.json").utf8)).root }

    /// The field names the code writes when nothing has its default value.
    private func fields(of id: String) throws -> Set<String> {
        let root = try JSONParser.parse(Array(DrawingFormatTests.canonical.utf8)).root
        let object = try #require(root["pages"]?.array?[0]["objects"]?.array?.first { $0["id"]?.string == id })
        guard case let .object(members) = object else { return [] }
        return Set(members.map(\.key)).subtracting(["tags", "future"]) // unknown fields of the test file
    }

    @Test func theSampleAndTheGuidesExampleAreCorrect() throws {
        let sample = try text("sample.devdraw")
        let drawing = try #require(DrawingReader.read(Array(sample.utf8)).drawing)
        #expect(String(decoding: DrawingWriter.write(drawing), as: UTF8.self) == sample)
        let guide = try text("FORMAT.md")
        let example = try #require(guide.components(separatedBy: "```json\n").dropFirst().first?.components(separatedBy: "```").first)
        let result = DrawingReader.read(Array(example.utf8))
        #expect(result.issues.isEmpty)
        #expect(try String(decoding: DrawingWriter.write(#require(result.drawing)), as: UTF8.self) == example)
    }

    @Test func theSchemaAndTheGuideListEveryField() throws {
        let definitions = try #require(schema()["$defs"])
        let guide = try text("FORMAT.md")
        for (definition, ids) in [("shape", ["a", "e", "g"]), ("connector", ["c"])] {
            guard case let .object(members) = definitions[definition]?["properties"] else { Issue.record("no \(definition)"); return }
            #expect(try Set(members.map(\.key)) == ids.reduce(into: []) { try $0.formUnion(fields(of: $1)) })
            for member in members { #expect(guide.contains("`\(member.key)`"), "\(member.key)") }
        }
        // The canonical file of the data tests holds every field, and one unknown field in each object.
        let link = try #require(JSONParser.parse(Array(DataLinkTests.canonical.utf8)).root["data"]?.array?[0])
        let query = try #require(link["queries"]?.array?[0])
        for (definition, example, unknown) in [("data", link, "color"), ("query", query, "note")] {
            guard case let .object(listed) = definitions[definition]?["properties"], case let .object(written) = example else {
                Issue.record("no \(definition)")
                return
            }
            #expect(Set(listed.map(\.key)) == Set(written.map(\.key)).subtracting([unknown]))
            for member in listed { #expect(guide.contains("| `\(member.key)` |"), "\(member.key)") }
        }
    }

    @Test func theSchemaAndTheGuideKnowThePaper() throws {
        let page = try #require(schema()["$defs"]?["page"]?["properties"])
        let root = try JSONParser.parse(Array(DrawingFormatTests.canonical.utf8)).root
        guard case let .object(listed) = page, case let .object(written) = root["pages"]?.array?[0] else { Issue.record("no page"); return }
        #expect(Set(listed.map(\.key)) == Set(written.map(\.key)).subtracting(["grid"]))
        #expect(page["paper"]?["items"]?["minimum"]?.double == Paper.sizes.lowerBound && page["paper"]?["items"]?["maximum"]?.double == Paper.sizes.upperBound)
        let guide = try text("FORMAT.md")
        for format in Paper.Format.allCases {
            let size = format.paper
            #expect(guide.contains("`[\(Int(size.width)), \(Int(size.height))]`") && guide.contains(format.rawValue.capitalized), "\(format)")
        }
    }

    @Test func theGuidesVariablesAreCorrect() throws {
        let guide = try text("FORMAT.md")
        let example = try #require(guide.components(separatedBy: "```\n").first { $0.hasPrefix("\"data\"") })
        let result = DrawingReader.read(Make.file(Make.box("a", #""text": "%results.se_x%""#), extra: example))
        #expect(result.issues.isEmpty)
        #expect(result.drawing?.variables.value(of: "results.se_x") == "0.50")
        let query = try #require(guide.components(separatedBy: "`").first { $0.hasPrefix("est WHERE") })
        #expect(throws: Never.self) { try TableQuery(query) }
        for name in ["id", "date", "time", "timestamp", "page", "filename", "label", "tooltip", "placeholder", "placeholders", "devdraw", "width",
                     "pagecount"]
        {
            #expect(DataNames.problem(withAlias: name) != nil && guide.contains("`\(name)`"))
        }
    }

    @Test func theSchemaHasTheCodesChoicesDefaultsAndLimits() throws {
        let definitions = try #require(schema()["$defs"])
        func property(_ definition: String, _ key: String) throws -> JSONValue { try #require(
            definitions[definition]?["properties"]?[key],
            "\(definition).\(key)",
        ) }
        func choices(_ definition: String, _ key: String) throws -> [String]? { try property(definition, key)["enum"]?.array?.compactMap(\.string) }
        #expect(try choices("shape", "type") == ShapeKind.allCases.map(\.rawValue))
        for definition in ["shape", "connector"] {
            #expect(try choices(definition, "dash") == Dash.allCases.map(\.rawValue))
            let font = try property(definition, "font")
            #expect(font["examples"]?.array?.compactMap(\.string) == LabelFont.bundled.map(\.rawValue))
            #expect(font["maxLength"]?.double == Double(LabelFont.maxLength))
            #expect(try choices(definition, "align") == HorizontalAlignment.allCases.map(\.rawValue))
        }
        #expect(try choices("shape", "verticalAlign") == VerticalAlignment.allCases.map(\.rawValue))
        #expect(try choices("connector", "route") == Routing.allCases.map(\.rawValue))
        #expect(try property("shape", "points")["maxItems"]?.double == Double(DrawingLimits.maxPoints))
        #expect(try property("connector", "points")["maxItems"]?.double == Double(DrawingLimits.maxPoints))
        #expect(try choices("connector", "startArrow") == Arrowhead.allCases.map(\.rawValue))

        // A file that spells out the schema's defaults must come back with none of them, because the writer leaves defaults out.
        for (kind, overrides) in [("rectangle", nil), ("text", "textShape"), ("path", "pathShape")] as [(String, String?)] {
            var fields: [String] = []
            guard case let .object(members) = definitions["shape"]?["properties"] else { return }
            for member in members {
                guard let value = overrides.flatMap({ definitions[$0]?["properties"]?[member.key]?["default"] }) ?? member.value["default"] else { continue }
                fields.append("\"\(member.key)\": \(value.compactText)")
            }
            #expect(fields.count == 14)
            // "closed" and "smooth" mean something only for a path, which also needs points.
            let points = kind == "path" ? [#""points": [[0, 0], [1, 1]]"#] : []
            if points.isEmpty { fields.removeAll { $0.hasPrefix("\"closed\"") || $0.hasPrefix("\"smooth\"") } }
            let box = Make.box("a", (points + fields).joined(separator: ", ")).replacing("rectangle", with: kind)
            let written = try String(decoding: DrawingWriter.write(Make.drawing(box)), as: UTF8.self)
            #expect(written.contains(Make.box("a", points.joined()).replacing("rectangle", with: kind)), "\(written)")
        }
        let connectorDefaults = ["points", "route", "stroke", "strokeWidth", "dash", "startArrow", "endArrow", "font", "fontSize", "align", "textColor"]
        let fields = try connectorDefaults.map { try "\"\($0)\": \(#require(property("connector", $0)["default"]).compactText)" }
        let plain = Make.link("c", #"{"point": [0, 0]}"#, #"{"point": [1, 1]}"#)
        let written = try String(decoding: DrawingWriter.write(Make.drawing(plain.dropLast() + ", " + fields.joined(separator: ", ") + "}")), as: UTF8.self)
        #expect(written.contains(plain), "\(written)")

        let limits: [(String, ClosedRange<Double>)] = [
            ("x", DrawingLimits.coordinate), ("width", DrawingLimits.size), ("rotation", DrawingLimits.rotation), ("strokeWidth", DrawingLimits.strokeWidth),
            ("radius", DrawingLimits.distance), ("fontSize", DrawingLimits.fontSize), ("padding", DrawingLimits.distance),
        ]
        for (key, range) in limits {
            #expect(
                try property("shape", key)["minimum"]?.double == range.lowerBound && property("shape", key)["maximum"]?.double == range.upperBound,
                "\(key)",
            )
        }
    }
}

// swiftlint:enable line_length
