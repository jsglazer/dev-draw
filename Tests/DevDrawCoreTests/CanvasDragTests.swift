import CoreGraphics
@testable import DevDrawCore
import Foundation
import Testing

/// Presses, drags and lets go, the way a canvas does.
private struct Desk {
    var drawing: Drawing
    var selection: Set<String> = []
    var tool = CanvasTool.select
    var snap = SnapSettings.off
    var guides: [Guide] = []

    init(_ objects: String) throws { drawing = try Make.drawing(objects) }

    var page: Page { drawing.pages[0] }

    @discardableResult
    mutating func drag(_ from: (Double, Double), _ to: (Double, Double)..., modifiers: CanvasDrag.Modifiers = []) throws -> CanvasDrag.Step {
        let state = CanvasState(drawing: drawing, pageID: "p", selection: selection, tool: tool, snap: snap, unit: 1, reach: 6)
        var drag = CanvasDrag(state, at: DrawingPoint(x: from.0, y: from.1), modifiers: modifiers)
        for point in to {
            let step = drag.move(to: DrawingPoint(x: point.0, y: point.1), modifiers: modifiers)
            guides = step.guides
        }
        let last = to.last ?? from
        let step = drag.end(at: DrawingPoint(x: last.0, y: last.1), modifiers: modifiers)
        for command in step.commands { _ = try drawing.apply(command) }
        selection = step.selection
        return step
    }

    func shape(_ id: String) throws -> DrawingShape { try #require(drawing.shape(id)) }
    func frame(_ id: String) throws -> [Double] { let shape = try shape(id); return [shape.x, shape.y, shape.width, shape.height] }

    func connector(_ id: String) throws -> Connector {
        guard case let .connector(connector) = drawing.object(id) else { throw EditError.unknownObject(id) }
        return connector
    }

    func ends(_ id: String) throws -> [DrawingPoint] {
        let route = try #require(page.route(of: connector(id)))
        return [route.start, route.end].map { DrawingPoint(x: Precision.round($0.x), y: Precision.round($0.y)) }
    }
}

func at(_ x: Double, _ y: Double, _ text: String) -> String {
    text.replacing("\"x\": 0, \"y\": 0", with: "\"x\": \(x), \"y\": \(y)")
}

/// `a` at 0, 0 and `b` at 300, 200, both 100 by 50.
let boxes = Make.box("a") + ", " + at(300, 200, Make.box("b"))

struct CanvasDragTests {
    // MARK: Selecting

    @Test func clicksSelect() throws {
        var desk = try Desk(boxes)
        try desk.drag((50, 25))
        #expect(desk.selection == ["a"])
        try desk.drag((350, 225), modifiers: .constrain)
        #expect(desk.selection == ["a", "b"])
        try desk.drag((50, 25), modifiers: .constrain)
        #expect(desk.selection == ["b"])
        try desk.drag((600, 600))
        #expect(desk.selection.isEmpty)
        #expect(try desk.drag((50, 25), (51, 26)).commands.isEmpty, "a shaky click moves nothing")
    }

    @Test func aRectangleSelectsWhatIsInside() throws {
        var desk = try Desk(boxes)
        try desk.drag((-10, -10), (120, 60))
        #expect(desk.selection == ["a"])
        let step = try desk.drag((500, 300), (250, 150), modifiers: .constrain)
        #expect(desk.selection == ["a", "b"] && step.marquee == CGRect(x: 250, y: 150, width: 250, height: 150))
        try desk.drag((-10, -10), (90, 60))
        #expect(desk.selection.isEmpty, "partly inside does not count")
    }

    @Test func groupsAreSelectedWhole() throws {
        var desk = try Desk(Make.box("a", #""group": "g""#) + ", " + at(300, 200, Make.box("b", #""group": "g""#)))
        try desk.drag((50, 25))
        #expect(desk.selection == ["a", "b"])
        try desk.drag((50, 25), (60, 35))
        #expect(try desk.frame("a") == [10, 10, 100, 50] && desk.frame("b") == [310, 210, 100, 50])
    }

    // MARK: Moving

    @Test func draggingMovesTheSelectionOrWhatIsUnderThePointer() throws {
        var desk = try Desk(boxes)
        try desk.drag((50, 25), (60, 30), (80, 65))
        #expect(try desk.frame("a") == [30, 40, 100, 50] && desk.selection == ["a"])
        desk.selection = ["a", "b"]
        try desk.drag((350, 225), (340, 225))
        #expect(try desk.frame("a") == [20, 40, 100, 50] && desk.frame("b") == [290, 200, 100, 50])
        try desk.drag((340, 225), (345, 285), modifiers: .constrain)
        #expect(try desk.frame("b") == [290, 260, 100, 50], "straight down")
    }

    @Test func movingSnapsAndShowsGuides() throws {
        var desk = try Desk(boxes)
        desk.snap = SnapSettings(grid: 10, toShapes: true, distance: 5)
        try desk.drag((50, 25), (347, 30))
        #expect(try desk.frame("a") == [300, 10, 100, 50])
        #expect(desk.guides.contains(Guide(from: DrawingPoint(x: 300, y: 10), to: DrawingPoint(x: 300, y: 250))))
        try desk.drag((350, 35), (353, 38), modifiers: .free)
        #expect(try desk.frame("a") == [303, 13, 100, 50])
    }

    // MARK: Resizing

    @Test("Each handle keeps the opposite side in place", arguments: [
        (100.0, 50.0, 120.0, 70.0, [0.0, 0, 120, 70]), (0, 0, -10, 5, [-10, 5, 110, 45]), (50, 0, 70, -20, [0, -20, 100, 70]), (
            100,
            25,
            60,
            90,
            [0, 0, 60, 50]
        ),
        (0, 50, 500, 500, [92, 0, 8, 500]),
    ])
    func resizing(x: Double, y: Double, toX: Double, toY: Double, expected: [Double]) throws {
        var desk = try Desk(Make.box("a"))
        desk.selection = ["a"]
        try desk.drag((x, y), (toX, toY))
        #expect(try desk.frame("a") == expected)
    }

    @Test(arguments: [0.0, 30, 90, 135, -60, 180])
    func resizingATurnedShapeKeepsTheOppositeCorner(degrees: Double) throws {
        for (x, y) in [(0.0, 0.0), (1, 0), (1, 1), (0, 1), (0.5, 0), (1, 0.5)] {
            var desk = try Desk(Make.box("a", "\"rotation\": \(degrees)"))
            desk.selection = ["a"]
            let before = try desk.shape("a").frame
            let handle = before.point(atX: x, y: y), fixed = before.point(atX: 1 - x, y: 1 - y)
            // 20 points outwards in the shape's own directions
            let outward = DrawingPoint(x: (x - 0.5) * 40, y: (y - 0.5) * 40).turned(by: degrees, about: DrawingPoint(x: 0, y: 0))
            try desk.drag((handle.x, handle.y), (handle.x + outward.x, handle.y + outward.y))
            let after = try desk.shape("a")
            #expect(after.frame.point(atX: 1 - x, y: 1 - y).distance(to: fixed) < 0.02, "\(x) \(y)")
            #expect(abs(after.width - (x == 0.5 ? 100 : 120)) < 0.02 && abs(after.height - (y == 0.5 ? 50 : 70)) < 0.02 && after.rotation == degrees)
        }
    }

    @Test func resizingCanKeepTheProportions() throws {
        var desk = try Desk(Make.box("a"))
        desk.selection = ["a"]
        try desk.drag((100, 50), (200, 60), modifiers: .constrain)
        #expect(try desk.frame("a") == [0, 0, 200, 100])
    }

    @Test func severalShapesAreStretchedTogether() throws {
        var desk = try Desk(boxes)
        desk.selection = ["a", "b"]
        try desk.drag((400, 250), (800, 250))
        #expect(try desk.frame("a") == [0, 0, 200, 50] && desk.frame("b") == [600, 200, 200, 50])
    }

    @Test func resizingSnapsTheDraggedEdge() throws {
        var desk = try Desk(boxes)
        desk.selection = ["a"]
        desk.snap = SnapSettings(grid: nil, toShapes: true, distance: 5)
        try desk.drag((100, 25), (297, 25))
        #expect(try desk.frame("a") == [0, 0, 300, 50] && desk.guides.contains { $0.from.x == 300 && $0.to.x == 300 })
    }

    // MARK: Turning

    @Test func turningStopsAtRoundAngles() throws {
        for ((x, y), modifiers, expected) in [
            ((150, 27), [], 90), ((95, 5), [], 66), ((95, 5), .constrain, 60), ((0, 25), [], -90), ((150, 26), .free, 91),
        ] as [((Double, Double), CanvasDrag.Modifiers, Double)] {
            var desk = try Desk(Make.box("a"))
            desk.selection = ["a"]
            try desk.drag((50, -24), (x, y), modifiers: modifiers)
            #expect(try desk.shape("a").rotation == expected, "\(x) \(y)")
            #expect(try desk.frame("a") == [0, 0, 100, 50])
        }
    }

    @Test func severalShapesTurnAboutTheirCommonCentre() throws {
        var desk = try Desk(boxes)
        desk.selection = ["a", "b"]
        try desk.drag((200, -24), (500, 125))
        #expect(try desk.frame("a") == [250, -50, 100, 50] && desk.frame("b") == [50, 250, 100, 50])
        #expect(try desk.shape("a").rotation == 90 && desk.shape("b").rotation == 90)
    }

    // MARK: Connectors

    private static let linked = boxes + ", " + Make.link("c", #"{"shape": "a", "at": [1, 0.5]}"#, #"{"shape": "b"}"#)

    @Test func connectorsStayAttached() throws {
        var desk = try Desk(Self.linked)
        // The straight line from a's right side to the middle of b goes in through b's top.
        #expect(try desk.ends("c") == [DrawingPoint(x: 100, y: 25), DrawingPoint(x: 350, y: 200)])
        try desk.drag((50, 25), (60, 45)) // move
        #expect(try desk.ends("c")[0] == DrawingPoint(x: 110, y: 45))
        try desk.drag((110, 70), (160, 120)) // resize by the bottom right corner
        #expect(try desk.frame("a") == [10, 20, 150, 100] && desk.ends("c")[0] == DrawingPoint(x: 160, y: 70))
        try desk.drag((85, -4), (300, 70)) // turn by 90°
        #expect(try desk.shape("a").rotation == 90 && desk.ends("c")[0] == DrawingPoint(x: 85, y: 145))
        for command in desk.page.removing(["a"]) { _ = try desk.drawing.apply(command) }
        #expect(desk.page.objects.map(\.id) == ["b"], "a connector goes with the shape it is attached to")
    }

    @Test func endsAttachToPlacesAndShapes() throws {
        var desk = try Desk(Self.linked)
        desk.selection = ["c"]
        let step = try desk.drag((350, 200), (304, 222))
        #expect(step.target == "b" && step.anchor == DrawingPoint(x: 300, y: 225))
        #expect(try desk.connector("c").to.place == .fixed(on: "b", at: DrawingPoint(x: 0, y: 0.5)))
        try desk.drag((300, 225), (330, 225))
        #expect(try desk.connector("c").to.place == .nearestSide(of: "b"))
        try desk.drag((350, 200), (352, 227))
        #expect(try desk.connector("c").to.place == .nearestSide(of: "b"), "the middle holds on to the whole shape")
        try desk.drag((350, 200), (200, 300))
        #expect(try desk.connector("c").to.place == .free(DrawingPoint(x: 200, y: 300)))
        try desk.drag((200, 300), (350, 225), modifiers: .free)
        #expect(try desk.connector("c").to.place == .free(DrawingPoint(x: 350, y: 225)))
    }

    @Test func bendsAreMadeMovedAndRemoved() throws {
        var desk = try Desk(boxes + ", " + Make.link("c", #"{"point": [0, 400]}"#, #"{"point": [200, 400]}"#))
        desk.selection = ["c"]
        try desk.drag((100, 400), (100, 450))
        #expect(try desk.connector("c").points == [DrawingPoint(x: 100, y: 450)])
        try desk.drag((50, 425), (40, 500))
        #expect(try desk.connector("c").points == [DrawingPoint(x: 40, y: 500), DrawingPoint(x: 100, y: 450)])
        try desk.drag((40, 500), (50, 427))
        #expect(try desk.connector("c").points == [DrawingPoint(x: 100, y: 450)], "back on the line")
        try desk.drag((100, 450), (100, 402))
        #expect(try desk.connector("c").points.isEmpty)
    }

    @Test func bendsFollowWhenBothShapesMove() throws {
        var desk = try Desk(Self.linked.replacing("\"to\"", with: "\"points\": [[200, 100]], \"to\""))
        for (moved, expected) in [(Set(["a"]), 200.0), (["a", "b"], 210)] {
            var copy = desk
            for command in desk.page.moving(moved, x: 10, y: 0) { _ = try copy.drawing.apply(command) }
            #expect(try copy.connector("c").points[0].x == expected)
        }
        desk.selection = ["c"]
        try desk.drag((275, 150), (275, 150))
        #expect(desk.selection == ["c"])
    }

    // MARK: Drawing

    @Test func drawingShapes() throws {
        var desk = try Desk(Make.box("rectangle-1"))
        desk.tool = .shape(.rectangle)
        desk.snap = SnapSettings(grid: 10, toShapes: false, distance: 5)
        let step = try desk.drag((303, 202), (398, 261))
        #expect(step.created == "rectangle-2" && desk.selection == ["rectangle-2"])
        #expect(try desk.frame("rectangle-2") == [300, 200, 100, 60])
        try desk.drag((500, 300), (440, 280), modifiers: .constrain)
        #expect(try desk.frame("rectangle-3") == [440, 240, 60, 60])
        desk.tool = .roundedRectangle
        try desk.drag((600, 400))
        #expect(try desk.frame("rectangle-4") == [520, 360, 160, 80] && desk.shape("rectangle-4").radius == 12, "a click makes one of the usual size")
        desk.tool = .shape(.text)
        try desk.drag((600, 500))
        #expect(try desk.frame("text-1") == [600, 500, 160, 24])
    }

    @Test func drawingConnectors() throws {
        var desk = try Desk(boxes)
        desk.tool = .arrow
        try desk.drag((50, 25), (350, 225))
        #expect(try desk.connector("connector-1").from.place == .nearestSide(of: "a") && desk.connector("connector-1").to.place == .nearestSide(of: "b"))
        desk.tool = .line
        try desk.drag((500, 300), (620, 310), modifiers: .constrain)
        let line = try desk.connector("connector-2")
        #expect(line.endArrow == .none && line.to.place == .free(DrawingPoint(x: 620, y: 300)))
        #expect(try desk.drag((40, 20), (60, 30)).commands.isEmpty, "both ends on one shape")
        #expect(try desk.drag((500, 500)).commands.isEmpty, "a click draws no line")
    }

    @Test func drawingFreehand() throws {
        var desk = try Desk(boxes)
        desk.tool = .freeform
        let state = CanvasState(drawing: desk.drawing, pageID: "p", selection: [], tool: .freeform, snap: .off, unit: 1, reach: 6)
        var drag = CanvasDrag(state, at: DrawingPoint(x: 600, y: 500))
        for step in 1 ... 180 {
            let angle = Double(step) * .pi / 90
            _ = drag.move(to: DrawingPoint(x: 500 + 100 * cos(angle), y: 500 + 100 * sin(angle)))
        }
        for command in drag.end(at: DrawingPoint(x: 600, y: 500)).commands { _ = try desk.drawing.apply(command) }
        let circle = try desk.shape("path-1")
        #expect(circle.isClosed && circle.isSmooth && (8 ... 40).contains(circle.points.count), "\(circle.points.count)")
        #expect(abs(circle.width - 200) < 2 && abs(circle.height - 200) < 2)
        try desk.drag((0, 700), (50, 700), (100, 700))
        #expect(try desk.frame("path-2") == [0, 700, 100, 1] && !desk.shape("path-2").isClosed)
    }

    @Test func aVeryLongTrailEndsQuickly() {
        let points = (0 ..< 100_000).map { DrawingPoint(x: Double($0), y: Double($0 % 7) * 10) }
        let time = ContinuousClock().measure { #expect(FreeformLine.simplified(Array(points.prefix(3000)), tolerance: 1).count > 100) }
        #expect(time < .seconds(20))
        #expect(FreeformLine.thinned(points, to: 5000).count == 5000)
    }

    /// Whatever is dragged where, the result must be a drawing that can be saved, or be refused as a whole.
    @Test(arguments: UInt64(1) ... 30)
    func randomDragsNeverBreakTheDrawing(seed: UInt64) throws {
        var random = SeededGenerator(state: seed)
        var history = try EditHistory(Make.drawing(Self.linked))
        let tools: [CanvasTool] = [.select, .select, .select, .select, .shape(.ellipse), .line, .arrow, .freeform, .roundedRectangle]
        var selection: Set<String> = [], changes = 0
        for _ in 0 ..< 60 {
            func number() -> Double { .random(in: -100 ... 500, using: &random) }
            let state = CanvasState(
                drawing: history.drawing, pageID: "p", selection: selection, tool: tools.randomElement(using: &random) ?? .select,
                snap: SnapSettings(grid: 10, toShapes: true, distance: 5), unit: 1, reach: 6,
            )
            let handles = SelectionHandles(state.page, selection: selection, unit: 1).handles
            let start = Bool.random(using: &random) ? handles.randomElement(using: &random)?.position : nil
            let modifiers = CanvasDrag.Modifiers(rawValue: .random(in: 0 ... 3, using: &random))
            var drag = CanvasDrag(state, at: start ?? DrawingPoint(x: number(), y: number()), modifiers: modifiers)
            _ = drag.move(to: DrawingPoint(x: number(), y: number()), modifiers: modifiers)
            let step = drag.end(at: DrawingPoint(x: number(), y: number()), modifiers: modifiers)
            try history.perform(step.commands)
            selection = step.selection
            changes += step.commands.count
            #expect(DrawingReader.read(DrawingWriter.write(history.drawing)).drawing == history.drawing)
            #expect(selection.isSubset(of: history.drawing.pages[0].objects.map(\.id)))
        }
        #expect(changes > 20)
        while history.canUndo { history.undo() }
        #expect(try history.drawing == Make.drawing(Self.linked))
    }
}
