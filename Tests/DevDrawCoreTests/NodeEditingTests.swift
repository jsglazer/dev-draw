import CoreGraphics
@testable import DevDrawCore
import Foundation
import Testing

/// The node tool, polygons that meet other shapes, merging, connectors that pick their side, and line jumps.
struct NodeEditingTests {
    private struct Desk {
        var drawing: Drawing
        var selection: Set<String> = []
        var tool = CanvasTool.select
        var corners: [DrawingPoint] = []
        var merges = false

        init(_ objects: String) throws { drawing = try Make.drawing(objects) }

        var page: Page { drawing.pages[0] }

        var state: CanvasState {
            var state = CanvasState(drawing: drawing, pageID: "p", selection: selection, tool: tool, snap: .off, unit: 1, reach: 6)
            state.corners = corners
            state.merges = merges
            return state
        }

        @discardableResult
        mutating func drag(_ from: (Double, Double), _ to: (Double, Double)...) throws -> CanvasDrag.Step {
            var drag = CanvasDrag(state, at: DrawingPoint(x: from.0, y: from.1))
            for point in to { _ = drag.move(to: DrawingPoint(x: point.0, y: point.1)) }
            let last = to.last ?? from
            return try apply(drag.end(at: DrawingPoint(x: last.0, y: last.1)))
        }

        /// One click of the polygon tool.
        @discardableResult
        mutating func click(_ x: Double, _ y: Double) throws -> CanvasDrag.Step { try drag((x, y)) }

        @discardableResult
        mutating func apply(_ step: CanvasDrag.Step) throws -> CanvasDrag.Step {
            for command in step.commands { _ = try drawing.apply(command) }
            selection = step.selection
            corners = step.corners
            return step
        }

        func shape(_ id: String) throws -> DrawingShape { try #require(drawing.shape(id)) }

        func nodes(_ id: String) throws -> [DrawingPoint] { try shape(id).nodePositions.map(Self.rounded) }

        static func rounded(_ point: DrawingPoint) -> DrawingPoint { DrawingPoint(x: (point.x * 10).rounded() / 10, y: (point.y * 10).rounded() / 10) }
    }

    private static func points(_ list: [(Double, Double)]) -> [DrawingPoint] { list.map { DrawingPoint(x: $0.0, y: $0.1) } }

    /// The same corners in a fixed order, wherever the outline starts.
    private static func sorted(_ points: [DrawingPoint]) -> [DrawingPoint] { points.sorted { ($0.x, $0.y) < ($1.x, $1.y) } }

    /// An open line from 0, 0 to 100, 0 to 100, 100.
    private static let line = #"{"id": "l", "type": "path", "x": 0, "y": 0, "width": 100, "height": 100, "points": [[0, 0], [1, 0], [1, 1]]}"#

    // MARK: Node tool

    @Test func movingACornerTurnsAShapeIntoAPolygon() throws {
        var desk = try Desk(Make.box("a", ##""fill": "#FF0000""##))
        desk.tool = .nodes
        desk.selection = ["a"]
        let handles = SelectionHandles(desk.page, selection: ["a"], unit: 1, editsNodes: true)
        #expect(handles.frame == nil && handles.handles.filter { if case .node = $0.kind { true } else { false } }.count == 4)
        try desk.drag((100, 50), (130, 80))
        let shape = try desk.shape("a")
        #expect(shape.kind == .path && shape.isClosed && !shape.isSmooth && shape.fill == RGBA(hex: "#FF0000"))
        #expect(try desk.nodes("a") == Self.points([(0, 0), (100, 0), (130, 80), (0, 50)]))
        #expect(desk.selection == ["a"])
    }

    @Test func nodesAreAddedAndRemoved() throws {
        var desk = try Desk(Self.line)
        desk.tool = .nodes
        desk.selection = ["l"]
        try desk.drag((50, 0), (50, -20)) // the handle halfway along the first side
        #expect(try desk.nodes("l") == Self.points([(0, 0), (50, -20), (100, 0), (100, 100)]))
        try desk.drag((50, -20), (98, 2)) // dropped on its neighbour
        #expect(try desk.nodes("l") == Self.points([(0, 0), (100, 0), (100, 100)]))
        try desk.drag((100, 100), (100, 2))
        #expect(try desk.nodes("l") == Self.points([(0, 0), (100, 0)]))
        try desk.drag((100, 0), (2, 0))
        #expect(try desk.nodes("l").count == 2, "an open line keeps at least two corners")
    }

    @Test func aTurnedShapeKeepsItsAngle() throws {
        var desk = try Desk(Make.box("a", #""rotation": 90"#))
        desk.tool = .nodes
        desk.selection = ["a"]
        let before = try desk.nodes("a")
        try desk.drag((before[0].x, before[0].y), (before[0].x + 10, before[0].y))
        let shape = try desk.shape("a")
        #expect(shape.rotation == 90)
        #expect(try desk.nodes("a") == [DrawingPoint(x: before[0].x + 10, y: before[0].y)] + before.dropFirst())
    }

    @Test func anEllipseBecomesASmoothPath() throws {
        let ellipse = Make.box("e").replacing("rectangle", with: "ellipse")
        var desk = try Desk(ellipse)
        desk.tool = .nodes
        desk.selection = ["e"]
        try desk.drag((100, 25), (120, 25))
        let shape = try desk.shape("e")
        #expect(shape.kind == .path && shape.isSmooth && shape.points.count == 8)
    }

    @Test func textAndPicturesHaveNoNodes() throws {
        let page = try Make.drawing(Make.box("t").replacing("rectangle", with: "text")).pages[0]
        #expect(SelectionHandles(page, selection: ["t"], unit: 1, editsNodes: true).handles.isEmpty)
    }

    // MARK: Polygons that meet shapes

    @Test func cornersSnapToCornersAndOutlines() throws {
        var desk = try Desk(Make.box("a"))
        desk.tool = .polygon
        let step = try desk.click(103, 52)
        #expect(desk.corners == Self.points([(100, 50)]) && step.target == "a" && step.anchor == DrawingPoint(x: 100, y: 50))
        try desk.click(50, 54)
        #expect(desk.corners.last == DrawingPoint(x: 50, y: 50), "onto the bottom side")
        try desk.click(300, 300)
        #expect(desk.corners.last == DrawingPoint(x: 300, y: 300))
    }

    @Test func anOpenPolylineJoinsTheLooseEndItStartsOn() throws {
        var desk = try Desk(Self.line)
        desk.tool = .polygon
        try desk.click(100, 100)
        try desk.click(0, 100)
        try desk.click(0, 100) // ends it as an open line
        #expect(desk.page.objects.count == 1 && desk.selection == ["l"])
        #expect(try desk.nodes("l") == Self.points([(0, 0), (100, 0), (100, 100), (0, 100)]))
        #expect(try !desk.shape("l").isClosed)
    }

    @Test func endingOnTheOtherLooseEndClosesThePath() throws {
        var desk = try Desk(Self.line)
        desk.tool = .polygon
        try desk.click(100, 100)
        try desk.click(0, 100)
        try desk.click(1, 1)
        try desk.click(1, 1)
        let shape = try desk.shape("l")
        #expect(shape.isClosed && shape.fill != nil && shape.points.count == 4)
    }

    @Test func aLineBetweenTwoLinesJoinsAllThree() throws {
        let other = #"{"id": "m", "type": "path", "x": 300, "y": 0, "width": 100, "height": 100, "points": [[0, 0], [1, 1]]}"#
        let linked = Make.box("box") + ", " + Make.link("c", #"{"shape": "box"}"#, #"{"shape": "m", "at": [0, 0]}"#)
        var desk = try Desk(Self.line + ", " + other + ", " + linked)
        desk.tool = .polygon
        try desk.click(100, 100)
        try desk.click(300, 0)
        try desk.click(300, 0)
        #expect(desk.drawing.shape("m") == nil)
        #expect(try desk.nodes("l") == Self.points([(0, 0), (100, 0), (100, 100), (300, 0), (400, 100)]))
        guard case let .connector(connector) = desk.drawing.object("c") else { throw EditError.unknownObject("c") }
        #expect(connector.to.place == .nearestSide(of: "l"), "a connector on the line that went away moves over")
    }

    // MARK: Merging

    @Test func aShapeStartedOnACornerMergesWhenSwitchedOn() throws {
        var desk = try Desk(Make.box("a", ##""fill": "#00FF00""##))
        desk.tool = .shape(.rectangle)
        var off = desk
        try off.drag((100, 0), (200, 50))
        #expect(off.page.objects.count == 2, "off by default")
        desk.merges = true
        let step = try desk.drag((102, 1), (200, 50))
        #expect(desk.page.objects.count == 1 && step.selection == ["a"] && step.created == nil)
        let shape = try desk.shape("a")
        #expect(shape.kind == .path && shape.isClosed && shape.fill == RGBA(hex: "#00FF00"))
        // One rectangle of 200 by 50: the side the two had in common is gone.
        #expect(try Self.sorted(desk.nodes("a")) == Self.sorted(Self.points([(0, 0), (200, 0), (200, 50), (0, 50)])))
    }

    @Test func overlappingShapesMergeIntoTheirOuterEdge() throws {
        var desk = try Desk(Make.box("a"))
        desk.tool = .shape(.rectangle)
        desk.merges = true
        try desk.drag((100, 50), (50, 100))
        #expect(try Self.sorted(desk.nodes("a")) == Self.sorted(Self.points([(0, 0), (100, 0), (100, 100), (50, 100), (50, 50), (0, 50)])))
    }

    @Test func shapesThatOnlyTouchAtACornerStaySeparate() throws {
        var desk = try Desk(Make.box("a"))
        desk.tool = .shape(.rectangle)
        desk.merges = true
        try desk.drag((100, 50), (200, 100))
        #expect(desk.page.objects.count == 2)
    }

    @Test func aClosedPolygonFromACornerMerges() throws {
        var desk = try Desk(Make.box("a"))
        desk.tool = .polygon
        desk.merges = true
        for (x, y) in [(100.0, 0.0), (150, 25), (100, 50), (100, 0)] { try desk.click(x, y) }
        #expect(desk.page.objects.count == 1)
        #expect(try Self.sorted(desk.nodes("a")) == Self.sorted(Self.points([(0, 0), (100, 0), (150, 25), (100, 50), (0, 50)])))
    }

    // MARK: Connectors that pick their side

    @Test(arguments: [
        ((300.0, 0.0), (100.0, 25.0)), ((0, 300), (50, 50)), ((-300, 10), (0, 25)), ((60, -300), (50, 0)),
    ])
    func anEndOnTheMiddleFacesTheOtherEnd(_ other: (Double, Double), _ expected: (Double, Double)) throws {
        let page = try Make.drawing(Make.box("a") + ", " + Make.link("c", #"{"shape": "a"}"#, "{\"point\": [\(other.0), \(other.1)]}")).pages[0]
        guard case let .connector(connector) = page.objects.last else { throw EditError.unknownObject("c") }
        #expect(try #require(page.route(of: connector)).start == DrawingPoint(x: expected.0, y: expected.1))
    }

    @Test func aPathIsLeftWhereTheLineCrossesItsOutline() throws {
        let triangle = #"{"id": "t", "type": "path", "x": 0, "y": 0, "width": 100, "height": 100, "points": [[0, 0], [1, 0], [0.5, 1]], "closed": true}"#
        let page = try Make.drawing(triangle + ", " + Make.link("c", #"{"shape": "t"}"#, #"{"point": [300, 300]}"#)).pages[0]
        guard case let .connector(connector) = page.objects.last else { throw EditError.unknownObject("c") }
        let start = try #require(page.route(of: connector)).start
        #expect(abs(start.x - 200.0 / 3) < 0.01 && abs(start.y - 200.0 / 3) < 0.01, "on the slanted side, not on a corner")
    }

    @Test func droppingAnEndOnTheMiddleAttachesToTheWholeShape() throws {
        var desk = try Desk(Make.box("a") + ", " + at(300, 200, Make.box("b").replacing("rectangle", with: "ellipse").replacing(
            "\"height\": 50", with: "\"height\": 50, \"fill\": \"none\"",
        )))
        desk.tool = .arrow
        let step = try desk.drag((100, 25), (349, 226))
        #expect(step.target == "b" && step.anchor == DrawingPoint(x: 350, y: 225))
        guard case let .connector(connector) = desk.drawing.object("connector-1") else { throw EditError.unknownObject("connector-1") }
        #expect(connector.to.place == .nearestSide(of: "b"), "even inside a shape without a fill")
        #expect(connector.jumps == .arc, "new lines jump")
    }

    // MARK: Line jumps

    @Test func crossingsAreFoundAlongTheLine() {
        let line = Curve(lines: Self.points([(0, 50), (200, 50)]))
        let others = [Curve(lines: Self.points([(150, 0), (150, 100)])), Curve(lines: Self.points([(50, 0), (50, 100)])),
                      Curve(lines: Self.points([(0, 50), (0, 100)]))]
        #expect(line.crossings(over: others, margin: 5) == Self.points([(50, 50), (150, 50)]), "in order, and not at a shared end")
        #expect(line.crossings(over: [Curve(lines: Self.points([(0, 60), (200, 60)]))], margin: 5).isEmpty)
    }

    @Test func jumpsRiseAboveTheLine() {
        let line = Curve(lines: Self.points([(0, 50), (200, 50)]))
        let arc = line.path(jumping: Self.points([(100, 50)]), radius: 5, style: .arc).boundingBoxOfPath
        #expect(abs(arc.minY - 45) < 0.1 && arc.maxY == 50)
        let gap = line.path(jumping: Self.points([(100, 50)]), radius: 5, style: .gap)
        #expect(gap.polylines().count == 2)
        #expect(line.path(jumping: [], radius: 5, style: .arc) == line.path)
    }

    @Test func jumpsAreKeptInTheFile() {
        var connector = Connector(id: "c", from: ConnectorEnd(.free(DrawingPoint(x: 0, y: 0))), to: ConnectorEnd(.free(DrawingPoint(x: 1, y: 1))))
        connector.jumps = .arc
        let text = Clipboard.text(for: [.connector(connector)])
        #expect(text.contains(#""jumps": "arc""#))
        #expect(Clipboard.objects(in: text) == [.connector(connector)])
        connector.jumps = .none
        #expect(!Clipboard.text(for: [.connector(connector)]).contains("jumps"))
    }
}

// MARK: Polygons drawn on another shape, with merging on

extension NodeEditingTests {
    private static let body = Make.path("a", [(54, 338), (353, 338), (353, 443), (788, 317), (683, 443), (683, 548), (368, 608), (308, 878), (54, 878)])
    private static let top = [(54.0, 338.0), (181, 56), (361, 167), (241, 257), (353, 338)]

    private func desk(_ objects: String) throws -> Desk {
        var desk = try Desk(objects)
        (desk.tool, desk.merges) = (.polygon, true)
        return desk
    }

    private func finish(_ desk: inout Desk) throws { try desk.apply(#require(CanvasDrag.finishing(desk.state))) }

    @Test func aPolygonThatEndsOnTheShapeMerges() throws {
        for corners in [Self.top, Self.top.reversed()] {
            var desk = try desk(Self.body)
            for (x, y) in corners { try desk.click(x + 2, y - 1) }
            try finish(&desk)
            #expect(desk.page.objects.map(\.id) == ["a"] && desk.selection == ["a"])
            #expect(try desk.shape("a").nodePositions.count == 12, "three new corners, and none in between")
            // It comes apart again.
            let back = desk.drawing.applying(desk.drawing.unmerging(["a"], on: desk.page).commands)
            #expect(back.pages[0].objects.count == 2)
        }
        var off = try desk(Self.body)
        off.merges = false
        for (x, y) in Self.top { try off.click(x, y) }
        try finish(&off)
        #expect(off.page.objects.count == 2, "only with the setting on")
    }

    @Test func aClosedPolygonMergesWhereverItBegins() throws {
        for start in Self.top.indices {
            var desk = try desk(Self.body)
            let corners = Array(Self.top[start...] + Self.top[..<start])
            for (x, y) in corners + [corners[0]] { try desk.click(x, y) }
            #expect(desk.page.objects.map(\.id) == ["a"], "begun at corner \(start)")
        }
    }

    @Test func aLineAroundAnInnerCornerFillsIt() throws {
        // From one end of the notch to the other, and the corner at its bottom goes.
        var desk = try desk(Self.body)
        for (x, y) in [(353.0, 338.0), (600, 200), (788, 317)] { try desk.click(x, y) }
        try finish(&desk)
        let nodes = try desk.nodes("a")
        #expect(desk.page.objects.count == 1 && nodes.count == 9 && !nodes.contains { $0.distance(to: DrawingPoint(x: 353, y: 443)) < 1 })
        let back = desk.drawing.applying(desk.drawing.unmerging(["a"], on: desk.page).commands)
        #expect(back.pages[0].objects.count == 2)
    }

    @Test func closingAnOlderLineMergesIt() throws {
        var desk = try desk(Self.body)
        desk.merges = false
        for (x, y) in Self.top { try desk.click(x, y) }
        try finish(&desk)
        desk.merges = true
        for (x, y) in [(54.0, 338.0), (353, 338)] { try desk.click(x, y) }
        try finish(&desk)
        #expect(desk.page.objects.map(\.id) == ["a"])
    }

    @Test func aLineThatEndsElsewhereStaysALine() throws {
        var desk = try desk(Self.body)
        for (x, y) in [(54.0, 338.0), (181, 56), (361, 167)] { try desk.click(x, y) }
        try finish(&desk)
        #expect(desk.page.objects.count == 2)
    }

    /// Each new polygon stands on a side of what all the others before have become, at places that have no exact number.
    @Test(arguments: [1.0, 1.37, 0.31]) func manyPolygonsMergeOneAfterTheOther(scale: Double) throws {
        for isClosed in [false, true] {
            // Typed and in steps, because older compilers give up on these expressions.
            let corners = (0 ..< 5).map { (index: Int) -> (Double, Double) in
                let angle = Double(index) * 1.2566
                return (sin(angle) * 211.3 * scale, cos(angle) * 187.7 * scale)
            }
            var desk = try desk(Make.path("a", corners))
            for round in 0 ..< 12 {
                let nodes = try desk.nodes("a"), count = nodes.count
                // The longest side has room outside.
                let lengths: [Double] = (0 ..< count).map { (index: Int) -> Double in nodes[index].distance(to: nodes[(index + 1) % count]) }
                let side = try #require(lengths.indices.max { lengths[$0] < lengths[$1] })
                let from = nodes[side], end = nodes[(side + 1) % count]
                // Every second one ends in the middle of the side.
                let to = round.isMultiple(of: 2) ? end : from + (end - from) * 0.61
                let middle = from + (to - from) * 0.5, across = DrawingPoint(x: to.y - from.y, y: from.x - to.x)
                // Farther from the side than a click snaps to it.
                let normal = across * max(0.3, 15 / from.distance(to: to))
                let isInside = try desk.shape("a").placedOutline.contains((middle + normal * 0.1).cgPoint)
                let tip = isInside ? middle + normal * -1 : middle + normal
                for point in [from, tip, to] { try desk.click(point.x, point.y) }
                if isClosed { try desk.click(from.x, from.y) } else { try finish(&desk) }
                #expect(desk.page.objects.count == 1, "round \(round), closed \(isClosed)")
                if desk.page.objects.count != 1 { return }
            }
        }
    }
}
