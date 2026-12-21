@testable import DevDrawCore
import Foundation
import Testing

/// Placeholders on pictures, SVG files, and the rows of data files that fill them.
struct ImageLibraryTests {
    // MARK: Fields

    @Test func placeholdersBecomeVariablesAndTheRestIsLiteral() throws {
        let field = ImageField(text: "IP*: {{ ip }} / {{mac addr}} {{}}", place: DrawingPoint(x: 0.5, y: 2))
        #expect(field.names == ["ip", "mac addr"] && field.place.y == 1)
        #expect(field.source(["ip": "inv.a_ip"]) == #"IP\*\: %inv.a_ip% \/ \{\{mac addr\}\} \{\{\}\}"#)
        let shown = try ParsedLabel(field.source([:]), .none)
        #expect(shown.equations.isEmpty)
        var bold = field
        bold.isBold = true
        #expect(bold.source([:]).hasPrefix("**IP"))
    }

    @Test func theFileOfFieldsComesBack() {
        let fields = [
            ImageField(text: "{{a}}", place: DrawingPoint(x: 0.25, y: 0.5), size: 0.2, alignment: .left, color: RGBA(red: 1, green: 0, blue: 0), isBold: true),
            ImageField(text: "x \"{{b}}\"", place: DrawingPoint(x: 1, y: 0)),
        ]
        #expect(ImageFieldFile.read(ImageFieldFile.write(fields)) == fields)
        #expect(ImageFieldFile.read(ImageFieldFile.write([])) == [] && ImageFieldFile.read(Array("{}".utf8)) == nil)
    }

    // MARK: SVG

    @Test func textsWithPlaceholdersAreTakenOutOfTheSVG() throws {
        let svg = """
        <?xml version="1.0"?>
        <svg xmlns="http://www.w3.org/2000/svg" width="200" height="100" viewBox="0 0 400 200">
          <style>.a > b { fill: red }</style>
          <rect x="1" y="2" width="10" height="10" fill="#abc"/>
          <text x="10" y="20">Title &amp; more</text>
          <g transform="translate(100 50) scale(2)" font-size="10" fill="#f00">
            <text x="50" y="25" text-anchor="middle" style="font-weight: bold">{{name}}</text>
          </g>
          <text x="40" y="160" font-size="20px"><tspan>IP: {{ip}}</tspan><tspan x="40" dy="1em">MAC</tspan>
            <tspan x="40" dy="20" fill="white">{{mac}}</tspan></text>
          <defs><text>{{hidden}}</text></defs>
        </svg>
        """
        let picture = try #require(SVGPicture(Data(svg.utf8)))
        #expect(picture.width == 200 && picture.height == 100)
        #expect(picture.fields == [
            ImageField(
                text: "{{name}}",
                place: DrawingPoint(x: 0.5, y: 0.5),
                size: 0.1,
                alignment: .center,
                color: RGBA(red: 1, green: 0, blue: 0),
                isBold: true,
            ),
            ImageField(text: "IP: {{ip}}", place: DrawingPoint(x: 0.1, y: 0.8), size: 0.1, alignment: .left),
            ImageField(text: "{{mac}}", place: DrawingPoint(x: 0.1, y: 1), size: 0.1, alignment: .left, color: RGBA(red: 1, green: 1, blue: 1)),
        ])
        let text = String(decoding: picture.data, as: UTF8.self)
        #expect(text.contains("Title &amp; more") && text.contains("MAC") && !text.contains("{{name}}") && !text.contains("{{ip}}") && !text
            .contains("{{mac}}"))
        #expect(SVGPicture(picture.data)?.fields == [], "the rest is still a good file")
    }

    @Test(arguments: ["", "text", "<html/>", "<svg/>", "<svg width=\"10\"><rect></svg>", "<svg width=\"100%\" height=\"100%\"/>"])
    func whatIsNoSVGIsRefused(_ text: String) { #expect(SVGPicture(Data(text.utf8)) == nil) }

    // MARK: Rows

    private static let csv = #"""
    name,IP Address,MAC,site
    nas01,10.0.0.5,aa:bb,home
    "sw ""1""",10.0.0.6,,home

    """#

    private func drawing() throws -> (Drawing, DataSource) {
        let line = ##"{"id": "i", "type": "image", "x": 0, "y": 0, "width": 9, "height": 9, "image": "data:image/png;base64,\##(ImageTests.pixel)", "##
            + ##""fields": [{"text": "{{ip_address}} {{mac}}", "at": [0, 0]}]}"##
        var drawing = try Make.drawing(line)
        _ = try drawing.apply(.setData([DataLink(alias: "inv", path: "inv.csv")]))
        return try (drawing, DataSource(fileName: "inv.csv", text: Self.csv))
    }

    @Test func columnsAreFoundByNameAndKeysAreUnique() throws {
        let table = try #require(drawing().1.tables[""])
        #expect(ImageRow.keyColumns(of: table) == ["name", "IP Address", "MAC"], "the site is the same twice")
        #expect(ImageRow.matches(for: ["ip_address", "mac", "owner"], in: table) == ["ip_address": "IP Address", "mac": "MAC"])
        #expect(ImageRow.keys(in: "name", of: table) == ["nas01", "sw \"1\""])
        #expect(ImageRow.keyColumns(of: DataTable(columns: ["n"], rows: [["1"], ["1.0"]])).isEmpty)
    }

    @Test func aRowFillsThePlaceholdersAndCanBeChanged() throws {
        var (drawing, source) = try drawing()
        let start = drawing
        var row = ImageRow(alias: "inv", table: "", keyColumn: "name", key: "nas01", columns: ["ip_address": "IP Address", "mac": "MAC"])
        for command in try drawing.linking("i", to: (row, source)) { _ = try drawing.apply(command) }
        let shape = try #require(drawing.shape("i"))
        #expect(shape.fieldValues == ["ip_address": "inv.nas01_IP_Address", "mac": "inv.nas01_MAC"] && drawing.row(of: shape) == row)
        #expect(drawing.variables.value(of: "inv.nas01_IP_Address") == "10.0.0.5" && drawing.data[0].queries.count == 2)
        #expect(DrawingReader.read(DrawingWriter.write(drawing)).drawing == drawing)
        #expect(try drawing.linking("i", to: (row, source)).isEmpty, "nothing changes the second time")

        // The queries of the row before go, and the names of others are left alone.
        (row.key, row.columns) = ("sw \"1\"", ["ip_address": "IP Address"])
        for command in try drawing.linking("i", to: (row, source)) { _ = try drawing.apply(command) }
        #expect(drawing.data[0].queries.map(\.name) == ["sw_1_IP_Address"] && drawing.data[0].values == ["sw_1_IP_Address": "10.0.0.6"])
        #expect(try drawing.row(of: #require(drawing.shape("i"))) == row)
        for command in try drawing.linking("i", to: nil) { _ = try drawing.apply(command) }
        #expect(drawing == start)
    }

    @Test func aQueryThatALabelUsesStays() throws {
        var (drawing, source) = try drawing()
        let row = ImageRow(alias: "inv", table: "", keyColumn: "name", key: "nas01", columns: ["mac": "MAC"])
        for command in try drawing.linking("i", to: (row, source)) { _ = try drawing.apply(command) }
        var text = DrawingShape(id: "t", kind: .text, x: 0, y: 0, width: 9, height: 9)
        text.label.text = "%inv.nas01_MAC%"
        _ = try drawing.apply(.insert(.shape(text), page: "p", index: 1))
        for command in try drawing.linking("i", to: nil) { _ = try drawing.apply(command) }
        #expect(drawing.data[0].queries.map(\.name) == ["nas01_MAC"] && drawing.shape("i")?.fieldValues == [:])
        #expect(throws: DataError.self) {
            try drawing.linking("i", to: (ImageRow(alias: "inv", table: "", keyColumn: "name", key: "x", columns: ["mac": "none"]), source))
        }
    }
}
