import CoreGraphics
@testable import DevDrawCore
import Testing

struct RouteTests {
    /// Where the pieces of a line meet, rounded like numbers in a file.
    static func points(_ curve: Curve) -> [DrawingPoint] {
        ([curve.start] + curve.segments.map(\.end)).map { DrawingPoint(x: Precision.round($0.x), y: Precision.round($0.y)) }
    }

    /// A page with two boxes of 100 by 50 and a connector between them.
    private func page(_ second: (Double, Double), _ from: ConnectorEnd.Place, _ to: ConnectorEnd.Place, _ routing: Routing,
                      points: [DrawingPoint] = []) -> Page
    {
        var connector = Connector(id: "c", from: ConnectorEnd(from), to: ConnectorEnd(to))
        connector.routing = routing
        connector.points = points
        return Page(id: "p", objects: [
            .shape(DrawingShape(id: "a", kind: .rectangle, x: 0, y: 0, width: 100, height: 50)),
            .shape(DrawingShape(id: "b", kind: .rectangle, x: second.0, y: second.1, width: 100, height: 50)),
            .connector(connector),
        ])
    }

    private func route(_ page: Page) throws -> Curve {
        guard case let .connector(connector) = page.objects.last else { throw EditError.unknownObject("c") }
        return try #require(page.route(of: connector))
    }

    private static func side(_ id: String, _ x: Double, _ y: Double) -> ConnectorEnd.Place { .fixed(on: id, at: DrawingPoint(x: x, y: y)) }

    struct Elbow: CustomTestStringConvertible {
        let name: String, second: (Double, Double), from: ConnectorEnd.Place, to: ConnectorEnd.Place, expected: [(Double, Double)]
        var testDescription: String { name }
    }

    static let elbows = [
        Elbow(name: "level", second: (300, 0), from: .nearestSide(of: "a"), to: .nearestSide(of: "b"), expected: [(100, 25), (300, 25)]),
        Elbow(name: "facing sides meet halfway", second: (300, 200), from: side("a", 1, 0.5), to: side("b", 0, 0.5),
              expected: [(100, 25), (200, 25), (200, 225), (300, 225)]),
        Elbow(name: "a narrow gap is shared", second: (110, 200), from: side("a", 1, 0.5), to: side("b", 0, 0.5),
              expected: [(100, 25), (105, 25), (105, 225), (110, 225)]),
        Elbow(name: "one corner", second: (300, 200), from: side("a", 1, 0.5), to: side("b", 0.5, 0), expected: [(100, 25), (350, 25), (350, 200)]),
        Elbow(name: "same side goes around", second: (300, 200), from: side("a", 1, 0.5), to: side("b", 1, 0.5),
              expected: [(100, 25), (420, 25), (420, 225), (400, 225)]),
        Elbow(name: "facing away makes an S", second: (-300, 200), from: side("a", 1, 0.5), to: side("b", 0, 0.5),
              expected: [(100, 25), (120, 25), (120, 125), (-320, 125), (-320, 225), (-300, 225)]),
        Elbow(name: "free ends", second: (300, 200), from: .free(DrawingPoint(x: 0, y: 0)), to: .free(DrawingPoint(x: 30, y: 40)),
              expected: [(0, 0), (30, 0), (30, 40)]),
    ]

    @Test(arguments: elbows)
    func elbowRoutes(_ elbow: Elbow) throws {
        let route = try route(page(elbow.second, elbow.from, elbow.to, .elbow))
        #expect(Self.points(route) == elbow.expected.map { DrawingPoint(x: $0.0, y: $0.1) })
    }

    /// For many placements: only level and upright pieces, no piece that goes straight back, and the first and last leave their shapes.
    @Test func elbowRoutesAreAlwaysSound() throws {
        let sides = [(0.0, 0.5), (1, 0.5), (0.5, 0), (0.5, 1)]
        for x in stride(from: -330.0, through: 330, by: 60) {
            for y in stride(from: -280.0, through: 280, by: 70) {
                for from in sides {
                    for to in sides {
                        let points = try Self.points(route(page((x, y), Self.side("a", from.0, from.1), Self.side("b", to.0, to.1), .elbow)))
                        let steps = zip(points, points.dropFirst()).map { $1 - $0 }
                        #expect(steps.allSatisfy { $0.x == 0 || $0.y == 0 })
                        #expect(zip(steps, steps.dropFirst()).allSatisfy { $0.dot($1) >= 0 }, "\(x) \(y) \(from) \(to): \(points)")
                        let outward = DrawingPoint(x: (from.0 - 0.5) * 2, y: (from.1 - 0.5) * 2), inward = DrawingPoint(
                            x: (0.5 - to.0) * 2,
                            y: (0.5 - to.1) * 2,
                        )
                        #expect((steps.first?.dot(outward) ?? 0) > 0 && (steps.last?.dot(inward) ?? 0) > 0, "\(x) \(y) \(from) \(to): \(points)")
                    }
                }
            }
        }
    }

    @Test func everyRouteGoesThroughItsBendPoints() throws {
        let bends = [DrawingPoint(x: 150, y: 200), DrawingPoint(x: 250, y: -80)]
        for routing in Routing.allCases {
            let route = try route(page((300, 0), .nearestSide(of: "a"), .nearestSide(of: "b"), routing, points: bends))
            for bend in bends { #expect(route.distance(to: bend) < 0.001, "\(routing)") }
            #expect(Set(route.segments.map(\.leg)) == [0, 1, 2])
            #expect(route.reversed.reversed == route)
        }
    }

    @Test func curvesLeaveAndArriveStraight() throws {
        let route = try route(page((300, 200), Self.side("a", 1, 0.5), Self.side("b", 0.5, 0), .curved))
        #expect(route.segments.count == 1)
        #expect(try #require(route.reversed.endDirection) == DrawingPoint(x: -1, y: 0))
        #expect(try #require(route.endDirection) == DrawingPoint(x: 0, y: 1))
        #expect(route.shortened(by: 10).end == route.end - DrawingPoint(x: 0, y: 10))
    }

    @Test func aLineWithoutLengthIsHarmless() {
        let point = DrawingPoint(x: 3, y: 4)
        let line = Curve(lines: [point, point])
        #expect(line.endDirection == nil && line.middle == point && line.shortened(by: 5) == line && line.distance(to: point) == 0)
    }
}

struct HitTests {
    private func shape(_ kind: ShapeKind, degrees: Double = 0, fill: Bool = true, text: String = "") -> DrawingShape {
        var shape = DrawingShape(id: "s", kind: kind, x: 0, y: 0, width: 200, height: 100)
        shape.rotation = degrees
        if !fill { shape.fill = nil } else { shape.fill = .black }
        shape.label.text = text
        return shape
    }

    @Test("Points on turned shapes", arguments: [
        (ShapeKind.rectangle, 0.0, 5.0, 5.0, true), (.rectangle, 0, 205, 50, false), (.rectangle, 90, 100, 140, true), (.rectangle, 90, 10, 50, false),
        (.rectangle, 45, 165, 115, true), (.rectangle, 45, 165, -15, false), (.ellipse, 0, 10, 10, false), (.ellipse, 0, 100, 50, true),
        (.diamond, 0, 30, 20, false), (.diamond, 90, 100, 130, true), (.triangle, 0, 20, 20, false), (.triangle, 180, 20, 20, true),
        (.text, 0, 5, 5, true), (.cylinder, 0, 100, 60, true), (.parallelogram, 0, 5, 5, false),
    ])
    func filled(_ kind: ShapeKind, degrees: Double, x: Double, y: Double, isHit: Bool) {
        #expect((shape(kind, degrees: degrees).hit(DrawingPoint(x: x, y: y), tolerance: 2) == .solid) == isHit)
    }

    @Test func aFrameDoesNotHideWhatIsInside() {
        let frame = shape(.rectangle, fill: false)
        var inner = DrawingShape(id: "inner", kind: .rectangle, x: 80, y: 30, width: 40, height: 40)
        let page = Page(id: "p", objects: [.shape(inner), .shape(frame)])
        #expect(page.object(at: DrawingPoint(x: 100, y: 50), tolerance: 3)?.id == "inner")
        #expect(page.object(at: DrawingPoint(x: 20, y: 50), tolerance: 3)?.id == "s", "nothing else is there")
        #expect(page.object(at: DrawingPoint(x: 1, y: 50), tolerance: 3)?.id == "s")
        inner.fill = nil
        #expect(Page(id: "p", objects: [.shape(frame), .shape(inner)]).object(at: DrawingPoint(x: 100, y: 50), tolerance: 3)?.id == "inner", "front first")
        #expect(shape(.rectangle, fill: false, text: "x").hit(DrawingPoint(x: 100, y: 50), tolerance: 3) == .solid)
    }

    @Test func linesAndTheirLabelsAreHit() {
        let line = Connector(id: "c", from: ConnectorEnd(.free(DrawingPoint(x: 0, y: 0))), to: ConnectorEnd(.free(DrawingPoint(x: 100, y: 100))))
        let page = Page(id: "p", objects: [.connector(line)])
        #expect(page.object(at: DrawingPoint(x: 52, y: 50), tolerance: 3)?.id == "c")
        #expect(page.object(at: DrawingPoint(x: 70, y: 50), tolerance: 3) == nil)
        #expect(page.object(at: DrawingPoint(x: 70, y: 50), tolerance: 3) { _ in CGSize(width: 60, height: 20) }?.id == "c")
    }

    @Test func openPathsHaveNoInside() {
        var path = shape(.path)
        path.points = [(0, 0), (1, 0), (1, 1)].map { DrawingPoint(x: $0.0, y: $0.1) }
        #expect(path.hit(DrawingPoint(x: 150, y: 40), tolerance: 3) == .none && path.hit(DrawingPoint(x: 199, y: 40), tolerance: 3) == .solid)
        path.isClosed = true
        #expect(path.hit(DrawingPoint(x: 150, y: 40), tolerance: 3) == .solid)
    }
}

struct SnappingTests {
    private let page = Page(id: "p", objects: [
        .shape(DrawingShape(id: "a", kind: .rectangle, x: 103, y: 200, width: 100, height: 50)),
        .shape(DrawingShape(id: "moving", kind: .rectangle, x: 0, y: 0, width: 40, height: 20)),
    ])

    @Test("Edges, centres and the grid", arguments: [
        // left edge to left edge; centre to centre; right edge to left edge; out of reach goes to the grid
        (105.0, 0.0, 103.0, 0.0), (131, 0, 133, 0), (61, 0, 63, 0), (72, 0, 70, 0),
        // top, middle and bottom
        (0, 202, 0, 200), (0, 217, 0, 215), (0, 232, 0, 230), (0, 148, 0, 150),
    ])
    func boxes(x: Double, y: Double, snappedX: Double, snappedY: Double) {
        let snapper = Snapper(page, excluding: ["moving"], SnapSettings(grid: 10, toShapes: true, distance: 4))
        let shift = snapper.shift(for: CGRect(x: x, y: y, width: 40, height: 20))
        #expect(x + shift.x == snappedX && y + shift.y == snappedY)
    }

    @Test func guidesReachFromTheMovedShapeToTheOther() {
        let snapper = Snapper(page, excluding: ["moving"], SnapSettings(grid: nil, toShapes: true, distance: 4))
        let guides = snapper.guides(for: CGRect(x: 103, y: 0, width: 40, height: 20))
        #expect(guides == [Guide(from: DrawingPoint(x: 103, y: 0), to: DrawingPoint(x: 103, y: 250))])
        #expect(snapper.guides(for: CGRect(x: 105, y: 0, width: 40, height: 20)).isEmpty)
    }

    @Test func offMeansOff() {
        let shift = Snapper(page, excluding: [], .off).shift(for: CGRect(x: 103.4, y: 1, width: 4, height: 2))
        #expect(shift == (0, 0))
    }

    @Test func turnedShapesSnapByTheirOuterEdges() {
        var shape = DrawingShape(id: "t", kind: .rectangle, x: 0, y: 0, width: 100, height: 50)
        shape.rotation = 90 // now 50 wide, from 25 to 75
        let snapper = Snapper(Page(id: "p", objects: [.shape(shape)]), excluding: [], SnapSettings(grid: nil, toShapes: true, distance: 4))
        #expect(abs(snapper.snapped(DrawingPoint(x: 77, y: 500)).x - 75) < 1e-9)
    }
}
