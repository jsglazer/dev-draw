@testable import DevDrawCore
import Foundation
import Testing

/// Names, perimeters and areas of objects, the order of layers, and data files with comments.
struct ObjectInfoTests {
    // MARK: Perimeter and area

    private func shape(_ kind: ShapeKind, _ width: Double, _ height: Double) -> DrawingShape {
        DrawingShape(id: "a", kind: kind, x: 1000, y: -500, width: width, height: height)
    }

    private func expect(_ shape: DrawingShape, _ length: Double, _ area: Double?, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let found = try #require(shape.measurement, sourceLocation: sourceLocation)
        #expect(abs(found.length - length) < 0.005 && (found.area == nil) == (area == nil), "\(found)", sourceLocation: sourceLocation)
        #expect(abs((found.area ?? 0) - (area ?? 0)) < 0.005, "\(found)", sourceLocation: sourceLocation)
    }

    @Test func shapesAreMeasured() throws {
        try expect(shape(.rectangle, 30, 40), 140, 1200)
        var rounded = shape(.rectangle, 100, 50)
        rounded.radius = 10
        rounded.rotation = 30
        try expect(rounded, 300 - 80 + 20 * .pi, 5000 - 400 + 100 * .pi)
        rounded.radius = 80 // no more than half of the short side
        try expect(rounded, 100 + 50 * .pi, 2500 + 625 * .pi)
        try expect(shape(.ellipse, 20, 20), 20 * .pi, 100 * .pi)
        try expect(shape(.triangle, 6, 4), 6 + 10, 12)
        try expect(shape(.diamond, 6, 8), 20, 24)
        try expect(shape(.parallelogram, 10, 4), 16 + 2 * 20.0.squareRoot(), 32)
        #expect(shape(.text, 10, 10).measurement == nil)
        // 170 of the side are straight, and each bulge adds 0.6 of a rectangle around its handles.
        let cylinder = try #require(shape(.cylinder, 100, 200).measurement)
        #expect(abs((cylinder.area ?? 0) - 19400) < 1 && cylinder.length > 540 && cylinder.length < 600, "\(cylinder)")
    }

    @Test func pathsAndLinesAreMeasured() throws {
        var path = shape(.path, 10, 10)
        path.points = [(0, 0), (1, 0), (1, 1), (0, 1)].map { DrawingPoint(x: $0.0, y: $0.1) }
        try expect(path, 30, nil)
        path.isClosed = true
        try expect(path, 40, 100)
        // A bow tie: both halves count, although they run in opposite directions.
        path.points = [(0, 0), (1, 1), (1, 0), (0, 1)].map { DrawingPoint(x: $0.0, y: $0.1) }
        try expect(path, 20 + 20 * 2.0.squareRoot(), 50)
        var line = Connector(id: "l", from: ConnectorEnd(.free(DrawingPoint(x: 0, y: 0))), to: ConnectorEnd(.free(DrawingPoint(x: 30, y: 40))))
        let page = Page(id: "p", objects: [])
        #expect(page.measurement(of: .connector(line)) == ShapeMeasure(length: 50, area: nil))
        line.points = [DrawingPoint(x: 30, y: 0)]
        #expect(page.measurement(of: .connector(line))?.length == 70)
    }

    @Test func measuresAreShownInTheUnit() {
        #expect(MeasureUnit.inches.text(length: 144) == "2 in" && MeasureUnit.inches.text(area: 72 * 72 * 1.5) == "\(1.5.formatted()) in²")
        #expect(MeasureUnit.pixels.text(area: 0.004) == "0 px²" && MeasureUnit.millimeters.text(length: 72) == "\(25.4.formatted()) mm")
    }

    // MARK: Names

    @Test func namesAreKeptInTheFile() throws {
        var drawing = Drawing.blank
        var box = shape(.rectangle, 10, 10)
        box.name = "  Router\n1 "
        var line = Connector(id: "l", from: ConnectorEnd(.nearestSide(of: "a")), to: ConnectorEnd(.free(DrawingPoint(x: 0, y: 0))))
        line.name = " "
        _ = try drawing.apply(.insert(.shape(box), page: "page-1", index: 0))
        _ = try drawing.apply(.insert(.connector(line), page: "page-1", index: 1))
        #expect(drawing.object("a")?.name == "Router 1" && drawing.object("l")?.name == nil)
        let bytes = DrawingWriter.write(drawing)
        #expect(String(decoding: bytes, as: UTF8.self).contains(#"{"id": "a", "type": "rectangle", "name": "Router 1", "x": 1000"#))
        let result = DrawingReader.read(bytes)
        #expect(result.drawing == drawing && result.issues.isEmpty)
        // Copies and polygons made of a shape are still called the same.
        #expect(box.copy(id: "b").name == box.name && line.copy(id: "m").name == line.name && box.asPath?.name == box.name)
        box.name = String(repeating: "x", count: 201)
        #expect(throws: EditError.self) { try drawing.apply(.update(.shape(box))) }
    }

    @Test func anUnusableNameStaysInTheFile() throws {
        // swiftlint:disable:next line_length
        let text = #"{"format": "devdraw", "version": 1, "pages": [{"id": "p", "objects": [{"id": "a", "type": "text", "name": 7, "x": 0, "y": 0, "width": 9, "height": 9}]}]}"#
        let result = DrawingReader.read(Array(text.utf8)), drawing = try #require(result.drawing)
        #expect(result.issues.map(\.severity) == [.error] && drawing.object("a")?.name == nil)
        #expect(String(decoding: DrawingWriter.write(drawing), as: UTF8.self).contains(#""name": 7"#))
    }

    // MARK: Layers

    @Test func layersMoveToAnyPlace() throws {
        var drawing = Drawing.blank
        for number in 1 ... 3 {
            var box = DrawingShape(id: "s\(number)", kind: .rectangle, x: 0, y: 0, width: 10, height: 10)
            if number > 1 { box.layer = "l\(number)" }
            _ = try drawing.apply(.insert(.shape(box), page: "page-1", index: .max))
        }
        // The first object names no layer, so it is on the lowest, and has to stay on that one.
        _ = try drawing.apply(.setLayers((1 ... 4).map { DrawingLayer(id: "l\($0)", name: "L\($0)") }, page: "page-1"))
        func order(_ ids: Set<String>, to index: Int) -> String {
            let page = drawing.applying(drawing.pages[0].movingLayers(ids, to: index)).pages[0]
            for number in 1 ... 3 { #expect(page.layer(of: page.objects[number - 1]).id == "l\(number)") }
            return page.allLayers.map { String($0.id.dropFirst()) }.joined()
        }
        #expect(order(["l1"], to: 4) == "2341" && order(["l1"], to: 2) == "2134" && order(["l4"], to: 0) == "4123")
        #expect(order(["l1", "l3"], to: 4) == "2413" && order(["l1", "l4"], to: 2) == "2143")
        for (id, index) in [("l1", 0), ("l1", 1), ("l4", 4), ("l4", 3), ("none", 2)] {
            #expect(drawing.pages[0].movingLayers([id], to: index).isEmpty, "\(id) is there already")
        }
    }

    // MARK: JSONC

    @Test func commentsInDataFilesAreIgnored() throws {
        let text = """
        // The model
        {
          "n": 0.50, /* as reported
             by R */ "url": "http://x.org/*a*/", // "n": 7
          "quote": "a \\" // b",
          "rows": [{"a": 1,}, {"a": 2}, /* last */ ],
        }
        """
        let source = try DataSource(fileName: "m.JSONC", text: text)
        #expect(source.values == ["n": "0.50", "url": "http://x.org/*a*/", "quote": "a \" // b"])
        #expect(source.tables["rows"]?.rows == [["1"], ["2"]])
        #expect(throws: DataError.self) { try DataSource(fileName: "m.json", text: text) }
        #expect(try DataSource(fileName: "m.jsonc", text: "\u{FEFF}{\"n\": 1}\r\n// end").values == ["n": "1"])
    }

    @Test(arguments: [
        ("{\n// a\n\"n\": x}", "Line 3"),
        ("{\n/* a\nb */\n\"n\" 1}", "Line 4"),
        ("{}\n/* a", "Line 2: A comment is not closed."),
        ("{\"a\": \"b", "Line 1"),
        ("/", "Line 1"),
        ("{\"a\": 1,, }", "Line 1"),
    ])
    func mistakesInJSONCNameTheLine(text: String, message: String) {
        let error = #expect(throws: DataError.self) { try DataSource(fileName: "m.jsonc", text: text) }
        #expect(error?.message.hasPrefix(message) == true, "\(String(describing: error))")
    }
}
