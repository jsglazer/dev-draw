import CoreGraphics
@testable import DevDrawCore
import Testing

struct PageAndFormatTests {
    // MARK: Paper

    @Test func formatsAreRecognisedInBothDirections() {
        #expect(Paper(width: 612, height: 792).format == .letter && Paper(width: 1224, height: 792).format == .ledger)
        #expect(Paper(width: 612, height: 793).format == nil)
        #expect(Paper.Format.legal.paper.turned.isLandscape && !Paper.Format.legal.paper.isLandscape)
    }

    @Test func thePaperCanBeSetUndoneAndSaved() throws {
        var history = try EditHistory(Make.drawing(Make.box("a")))
        try history.perform([.setPaper(Paper(width: 100.004, height: 200), page: "p")])
        #expect(history.drawing.pages[0].paper == Paper(width: 100, height: 200))
        #expect(String(decoding: DrawingWriter.write(history.drawing), as: UTF8.self).contains("\"paper\": [100, 200]"))
        #expect(DrawingReader.read(DrawingWriter.write(history.drawing)).drawing == history.drawing)
        history.undo()
        #expect(history.drawing.pages[0].paper == nil)
        for bad in [9, 14401, Double.nan, .infinity] {
            #expect(throws: EditError.self) { try history.perform([.setPaper(Paper(width: bad, height: 100), page: "p")]) }
        }
    }

    @Test(arguments: ["[612]", "[1, 100]", "\"letter\"", "[612, 99999]"])
    func anUnusablePaperIsReportedAndKept(paper: String) throws {
        let result = DrawingReader.read(Make.file("", pageExtra: "\"paper\": \(paper), "))
        #expect(result.issues.map(\.severity) == [.error])
        let drawing = try #require(result.drawing)
        #expect(drawing.pages[0].paper == nil)
        #expect(String(decoding: DrawingWriter.write(drawing), as: UTF8.self).contains("\"paper\": \(paper)"))
    }

    @Test func anInfiniteCanvasHasRoomOnEverySide() throws {
        let page = try Make.drawing(at(5000, -3000, Make.box("a"))).pages[0]
        let area = page.area
        #expect(page.sheet == nil)
        #expect(area.x <= -2000 && area.y <= -5000 && area.x + area.width >= 7100 && area.y + area.height >= 2820)
        var drawing = try Make.drawing(Make.box("a"))
        _ = try drawing.apply(.setPaper(Paper.Format.letter.paper, page: "p"))
        #expect(drawing.pages[0].sheet == CGRect(x: 0, y: 0, width: 612, height: 792))
        #expect(drawing.pages[0].home.width == 612 && drawing.pages[0].area.width == 732)
    }

    // MARK: Format

    @Test func aFormatChangesTheLooksAndNothingElse() throws {
        let looks = ##""fill": "#FF0000", "stroke": "#00FF00", "strokeWidth": 4, "dash": "dashed", "radius": 9, "padding": 3, "verticalAlign": "top""##
            + ##", "fontSize": 20, "align": "right", "textColor": "#0000FF""##
        let drawing = try Make.drawing([
            Make.box("a", looks + ", \"rotation\": 30, \"group\": \"g\", \"text\": \"one\""),
            Make.box("b", "\"text\": \"two\""), Make.link("c", "{\"shape\": \"a\"}", "{\"shape\": \"b\"}"),
        ].joined(separator: ","))
        let page = drawing.pages[0]
        let a = try #require(page.shape("a")), source = try #require(drawing.object("a"))
        let new = drawing.applying(page.changing(["b", "c"], ObjectFormat(source).apply))
        let b = try #require(new.shape("b"))
        #expect(b.fill == a.fill && b.stroke == a.stroke && b.radius == 9 && b.label.style == a.label.style && b.padding == 3 && b.verticalAlignment == .top)
        #expect(b.label.text == "two" && b.rotation == 0 && b.group == nil && b.x == 0)
        guard case let .connector(c) = new.object("c"), case let .connector(old) = drawing.object("c") else { Issue.record("no connector"); return }
        #expect(c.stroke == a.stroke && c.label.style == a.label.style && c.endArrow == old.endArrow && c.from == old.from)
        // The other way round, the shape keeps what a line does not have.
        let back = new.applying(new.pages[0].changing(["a"], ObjectFormat(.connector(old)).apply))
        #expect(back.shape("a")?.stroke == old.stroke && back.shape("a")?.fill == a.fill)
    }

    @Test func aConnectorGivesItsRouteAndArrows() throws {
        let ends = ("{\"point\": [0, 0]}", "{\"point\": [9, 9]}")
        var drawing = try Make.drawing([Make.link("c", ends.0, ends.1), Make.link("d", ends.0, ends.1)].joined(separator: ","))
        guard case var .connector(source) = drawing.object("c") else { Issue.record("no connector"); return }
        (source.startArrow, source.endArrow, source.routing, source.stroke.width) = (.arrow, .none, .curved, 5)
        source.points = [DrawingPoint(x: 5, y: 0)]
        _ = try drawing.apply(.update(.connector(source)))
        let new = drawing.applying(drawing.pages[0].changing(["d"], ObjectFormat(.connector(source)).apply))
        guard case let .connector(changed) = new.object("d") else { Issue.record("no connector"); return }
        #expect(changed.startArrow == .arrow && changed.endArrow == .none && changed.routing == .curved && changed.stroke.width == 5)
        #expect(changed.points.isEmpty, "Its bends are its own")
    }

    @Test func aConnectorNeverBecomesInvisible() throws {
        let drawing = try Make
            .drawing([Make.box("a", "\"stroke\": \"none\""), Make.link("c", "{\"shape\": \"a\"}", "{\"point\": [9, 9]}")].joined(separator: ","))
        let source = try #require(drawing.object("a"))
        let new = drawing.applying(drawing.pages[0].changing(["c"], ObjectFormat(source).apply))
        #expect(new.object("c")?.stroke.color != nil)
    }

    // MARK: Units

    @Test func units() {
        #expect(MeasureUnit.inches.points == 72 && abs(MeasureUnit.centimeters.points * 2.54 - 72) < 1e-9 && MeasureUnit.pixels.points == 1)
        for unit in MeasureUnit.allCases where unit != .pixels {
            // A strong line falls on every whole inch or centimetre.
            let strong = unit.grid.step * Double(unit.grid.strong)
            #expect(abs(strong - (unit == .inches ? 72 : 72 / 2.54)) < 1e-9, "\(unit)")
        }
    }
}

struct PolygonTests {
    private func state(_ corners: [(Double, Double)], snap: SnapSettings = .off) throws -> CanvasState {
        var state = try CanvasState(drawing: Make.drawing(Make.box("path1")), pageID: "p", selection: [], tool: .polygon, snap: snap, unit: 1, reach: 6)
        state.corners = corners.map { DrawingPoint(x: $0.0, y: $0.1) }
        return state
    }

    private func click(_ x: Double, _ y: Double, _ state: CanvasState, _ modifiers: CanvasDrag.Modifiers = []) -> CanvasDrag.Step {
        CanvasDrag(state, at: DrawingPoint(x: x, y: y)).end(at: DrawingPoint(x: x, y: y), modifiers: modifiers)
    }

    private func shape(_ step: CanvasDrag.Step) -> DrawingShape? {
        if case let .insert(.shape(shape), _, _) = step.commands.first { shape } else { nil }
    }

    @Test func eachClickAddsACorner() throws {
        let first = try click(10, 10, state([]))
        #expect(first.corners == [DrawingPoint(x: 10, y: 10)] && first.commands.isEmpty)
        #expect(try click(110, 10, state([(10, 10)])).corners.count == 2)
        // A drag puts the corner where it ends.
        var drag = try CanvasDrag(state([(10, 10)]), at: DrawingPoint(x: 50, y: 50))
        #expect(drag.move(to: DrawingPoint(x: 90, y: 50)).corners.last == DrawingPoint(x: 90, y: 50))
        #expect(drag.end(at: DrawingPoint(x: 100, y: 60)).corners.last == DrawingPoint(x: 100, y: 60))
    }

    @Test func clickingTheBeginningCloses() throws {
        let step = try click(12, 13, state([(10, 10), (110, 10), (60, 90)]))
        let shape = try #require(self.shape(step))
        #expect(shape.kind == .path && shape.isClosed && !shape.isSmooth && shape.fill != nil && shape.id != "path1")
        #expect([shape.x, shape.y, shape.width, shape.height] == [10, 10, 100, 80])
        #expect(shape.points == [DrawingPoint(x: 0, y: 0), DrawingPoint(x: 1, y: 0), DrawingPoint(x: 0.5, y: 1)])
        #expect(step.created == shape.id && step.selection == [shape.id] && step.corners.isEmpty)
        // Two corners enclose nothing.
        #expect(try click(12, 10, state([(10, 10), (110, 10)])).commands.isEmpty)
    }

    @Test func clickingTheLastCornerAgainEndsAnOpenLine() throws {
        let step = try click(110, 11, state([(10, 10), (110, 10)]))
        #expect(shape(step)?.isClosed == false && shape(step)?.fill == nil)
        #expect(try click(10, 10, state([(10, 10)])).corners.count == 1, "a double click at the start")
        #expect(try CanvasDrag.finishing(state([(10, 10), (30, 40), (50, 10)]))?.created != nil)
        #expect(try CanvasDrag.finishing(state([(10, 10)])) == nil)
    }

    @Test func thereIsALimitToTheCorners() throws {
        let corners = (0 ... DrawingLimits.maxPoints + 10).map { (Double($0), $0.isMultiple(of: 2) ? 0.0 : 500) }
        let state = try state(corners), step = try #require(CanvasDrag.finishing(state))
        #expect(shape(step)?.points.count == DrawingLimits.maxPoints && state.drawing.applying(step.commands) != state.drawing)
    }

    @Test func cornersSnapOrKeepAnAngle() throws {
        let grid = SnapSettings(grid: 10, toShapes: false, distance: 6)
        #expect(try click(113, 48, state([(10, 10)], snap: grid)).corners.last == DrawingPoint(x: 110, y: 50))
        let level = try #require(try click(113, 14, state([(10, 10)], snap: grid), .constrain).corners.last)
        #expect(abs(level.y - 10) < 1e-9 && abs(level.x - 113) < 1e-9)
    }

    @Test func aPolygonHasFillLineAndText() throws {
        var drawing = try state([]).drawing
        let step = try click(10, 10, state([(10, 10), (110, 10), (60, 90)]))
        for command in step.commands { _ = try drawing.apply(command) }
        var shape = try #require(drawing.shape(step.created ?? ""))
        shape.label.text = "**inside**"
        shape.fill = RGBA(hex: "#FF0000")
        _ = try drawing.apply(.update(.shape(shape)))
        #expect(DrawingReader.read(DrawingWriter.write(drawing)).drawing?.shape(shape.id) == shape)
    }
}
