import CoreGraphics
@testable import DevDrawCore
import Foundation
import Testing

/// Merge and Unmerge for selected shapes.
struct ShapeMergingTests {
    private static func box(_ id: String, _ x: Double, _ y: Double = 0, _ more: String = "") -> String {
        "{\"id\": \"\(id)\", \"type\": \"rectangle\", \"x\": \(x), \"y\": \(y), \"width\": 100, \"height\": 50\(more)}"
    }

    /// Carries out commands that must fit, and checks undo and the file.
    private func after(_ commands: [EditCommand], _ drawing: Drawing) throws -> Drawing {
        var history = EditHistory(drawing)
        try history.perform(commands)
        let new = history.drawing
        history.undo()
        #expect(history.drawing == drawing)
        let read = DrawingReader.read(DrawingWriter.write(new))
        #expect(read.drawing == new && read.issues.isEmpty, "\(read.issues)")
        return new
    }

    private func merged(_ drawing: Drawing, _ ids: Set<String>) throws -> Drawing {
        try after(#require(drawing.pages[0].merging(ids)).commands, drawing)
    }

    private func unmerged(_ drawing: Drawing, _ ids: Set<String>) throws -> Drawing {
        try after(drawing.unmerging(ids, on: drawing.pages[0]).commands, drawing)
    }

    @Test func mergingAndUnmergingGiveTheSameDrawing() throws {
        let objects = [
            Self.box("a", 0, 0, ##", "fill": "#00FF00", "text": "one""##), Self.box("b", 100, 0, #", "text": "two""#), Self.box("c", 150, 25), Self.box(
                "far",
                500,
            ),
            Make.link("inner", #"{"shape": "a"}"#, #"{"shape": "b"}"#), Make.link("outer", #"{"shape": "b", "at": [1, 0]}"#, #"{"shape": "far"}"#),
        ]
        let drawing = try Make.drawing(objects.joined(separator: ", ")), page = drawing.pages[0]
        #expect(page.canMerge(["a", "b", "inner"]) && !page.canMerge(["a"]) && !page.canMerge(["a", "outer"]) && !page.canUnmerge(["a"]))
        let new = try merged(drawing, ["a", "b", "c"]), shape = try #require(new.shape("a"))
        #expect(new.pages[0].objects.map(\.id) == ["a", "far", "outer"])
        #expect(shape.kind == .path && shape.isClosed && shape.fill == RGBA(hex: "#00FF00") && shape.label.text == "one\ntwo")
        #expect(shape.frame == RotatedRect(x: 0, y: 0, width: 250, height: 75, degrees: 0))
        guard case let .connector(outer) = new.object("outer") else { Issue.record("no line"); return }
        #expect(outer.from.place == .nearestSide(of: "a") && outer.to.place == .nearestSide(of: "far"))

        let back = try unmerged(new, ["a"])
        #expect(Set(back.pages[0].objects.map(\.id)) == Set(page.objects.map(\.id)))
        for object in page.objects { #expect(back.object(object.id) == object) }
    }

    @Test func partsFollowTheMergedShape() throws {
        let drawing = try merged(Make.drawing(Self.box("a", 0) + ", " + Self.box("b", 100)), ["a", "b"])
        var shape = try #require(drawing.shape("a"))
        (shape.x, shape.y, shape.width, shape.height) = (10, 20, 400, 100)
        shape.fill = nil
        let back = try unmerged(after([.update(.shape(shape))], drawing), ["a"])
        #expect(back.shape("a")?.frame == RotatedRect(x: 10, y: 20, width: 200, height: 100, degrees: 0))
        #expect(back.shape("b")?.frame == RotatedRect(x: 210, y: 20, width: 200, height: 100, degrees: 0))
        #expect(back.shape("b")?.fill == DrawingDefaults.fill, "each has its own looks again")
        // A quarter turn about the middle puts one above the other.
        shape = try #require(drawing.shape("a"))
        shape.rotation = 90
        let turned = try unmerged(after([.update(.shape(shape))], drawing), ["a"])
        #expect(turned.shape("a")?.center == DrawingPoint(x: 100, y: -25) && turned.shape("b")?.center == DrawingPoint(x: 100, y: 75))
        #expect(turned.shape("b")?.rotation == 90)
    }

    @Test func aCopyComesApartUnderNewNames() throws {
        let drawing = try merged(
            Make.drawing(Self.box("a", 0) + ", " + Self.box("b", 100) + ", " + Make.link("l", #"{"shape": "a"}"#, #"{"shape": "b"}"#)),
            ["a", "b"],
        )
        let page = drawing.pages[0]
        let (commands, ids) = drawing.adding(page.copies(of: ["a"]), to: page, x: 0, y: 200)
        let both = try after(commands, drawing)
        let back = try unmerged(both, ids.union(["a"]))
        #expect(back.pages[0].objects.count == 6 && Set(back.pages[0].objects.map(\.id)).count == 6)
        #expect(back.shape("b")?.y == 0)
        let copies = back.pages[0].objects.compactMap { if case let .connector(line) = $0, line.id != "l" { line } else { nil } }
        #expect(copies.count == 1 && copies[0].targets.allSatisfy { back.shape($0)?.y == 200 })
    }

    @Test func aMergedShapeCanBeMergedAgain() throws {
        let drawing = try Make.drawing([Self.box("a", 0), Self.box("b", 100), Self.box("c", 200)].joined(separator: ", "))
        let twice = try merged(merged(drawing, ["a", "b"]), ["a", "c"])
        #expect(twice.pages[0].objects.map(\.id) == ["a"])
        let once = try unmerged(twice, ["a"])
        #expect(once.pages[0].objects.map(\.id) == ["a", "c"] && once.pages[0].canUnmerge(["a"]))
        #expect(try Set(unmerged(once, ["a"]).pages[0].objects.map(\.id)) == ["a", "b", "c"])
    }

    @Test func whatDoesNotTouchOrHasAHoleStaysApart() throws {
        #expect(try Make.drawing(Self.box("a", 0) + ", " + Self.box("b", 300)).pages[0].merging(["a", "b"]) == nil)
        let ring = [(0, 0, 90, 30), (60, 0, 30, 90), (0, 60, 90, 30), (0, 0, 30, 90)].enumerated().map {
            "{\"id\": \"r\($0.offset)\", \"type\": \"rectangle\", \"x\": \($0.element.0), \"y\": \($0.element.1), "
                + "\"width\": \($0.element.2), \"height\": \($0.element.3)}"
        }
        #expect(try Make.drawing(ring.joined(separator: ", ")).pages[0].merging(["r0", "r1", "r2", "r3"]) == nil)
    }

    @Test func anUnusableListIsKeptInTheFile() throws {
        let line = #"{"id": "a", "type": "path", "x": 0, "y": 0, "width": 9, "height": 9, "points": [[0, 0], [1, 1]], "#
            + #""mergedFrom": [{"id": "b"}]}"#
        let result = DrawingReader.read(Make.file(line)), drawing = try #require(result.drawing)
        #expect(result.issues.count == 1 && !drawing.pages[0].canUnmerge(["a"]))
        #expect(String(decoding: DrawingWriter.write(drawing), as: UTF8.self).contains(#""mergedFrom": [{"id": "b"}]"#))
    }
}
