import CoreGraphics
import Foundation

/// Drawing connectors and moving their ends and bends.
extension CanvasDrag {
    /// What an end at this point would hold on to: a marked place on a shape, the shape as a whole, or nothing.
    static func attachment(
        at point: DrawingPoint, in page: Page, _ state: CanvasState, snaps: Bool,
    ) -> (end: ConnectorEnd, target: String?, guides: [Guide]) {
        let reach = max(state.reach, 8) * state.unit
        guard snaps else { return (ConnectorEnd(.free(point)), nil, []) }
        for case let .shape(shape) in page.objects.reversed() {
            let places = shape.anchors.map { ($0, shape.frame.point(atX: $0.x, y: $0.y).distance(to: point)) }
            if let near = places.min(by: { $0.1 < $1.1 }), near.1 <= reach { return (ConnectorEnd(.fixed(on: shape.id, at: near.0)), shape.id, []) }
            if shape.hit(point, tolerance: reach / 2) == .solid { return (ConnectorEnd(.nearestSide(of: shape.id)), shape.id, []) }
        }
        let snapper = Snapper(page, excluding: [], state.snap)
        let place = snapper.snapped(point)
        return (ConnectorEnd(.free(place)), nil, snapper.guides(for: CGRect(origin: place.cgPoint, size: .zero)))
    }

    /// Keeps a line level or upright, or at 45°.
    private func straightened(_ point: DrawingPoint, from origin: DrawingPoint?, _ modifiers: Modifiers) -> DrawingPoint {
        guard modifiers.contains(.constrain), let origin else { return point }
        let offset = point - origin
        let angle = (atan2(offset.y, offset.x) / (.pi / 4)).rounded() * .pi / 4
        let direction = DrawingPoint(x: cos(angle), y: sin(angle))
        return origin + direction * offset.dot(direction)
    }

    func moveEnd(of connector: Connector, isStart: Bool, to point: DrawingPoint, _ modifiers: Modifiers) -> Step {
        let point = straightened(point, from: page.route(of: connector).map { isStart ? $0.end : $0.start }, modifiers)
        let found = Self.attachment(at: point, in: page, state, snaps: !modifiers.contains(.free))
        var connector = connector
        if isStart { connector.from.place = found.end.place } else { connector.to.place = found.end.place }
        return Step(commands: page.changing([connector.id]) { $0 = .connector(connector) }, selection: selection, guides: found.guides, target: found.target)
    }

    func moveBend(of connector: Connector, _ index: Int, to point: DrawingPoint, _ modifiers: Modifiers, isFinal: Bool) -> Step {
        let snapper = snapper(excluding: [], modifiers)
        let place = snapper.snapped(point)
        var connector = connector
        connector.points[index] = place
        if isFinal {
            // A bend that is dropped where the line would run without it is no longer needed.
            var without = connector
            without.points.remove(at: index)
            if let route = page.route(of: without), route.distance(to: point) <= 5 * state.unit { connector = without }
        }
        return Step(
            commands: page.changing([connector.id]) { $0 = .connector(connector) }, selection: selection,
            guides: snapper.guides(for: CGRect(origin: place.cgPoint, size: .zero)),
        )
    }

    func drawConnector(_ connector: Connector, to point: DrawingPoint, _ modifiers: Modifiers) -> Step {
        let origin: DrawingPoint? = if case let .free(point) = connector.from.place { point } else { start }
        let found = Self.attachment(at: straightened(point, from: origin, modifiers), in: page, state, snaps: !modifiers.contains(.free))
        var connector = connector
        connector.to = found.end
        // Both ends on the same shape without a place of their own would leave a line without length.
        if case let .nearestSide(id) = connector.to.place, connector.from.place == .nearestSide(of: id) { return Step(selection: []) }
        return Step(
            commands: [.insert(.connector(connector), page: page.id, index: .max)], selection: [newID],
            guides: found.guides, target: found.target, created: newID,
        )
    }
}

/// Drawing shapes.
extension CanvasDrag {
    func drawShape(to point: DrawingPoint, _ modifiers: Modifiers) -> Step {
        let snapper = snapper(excluding: [], modifiers)
        let from = snapper.snapped(start)
        var to = snapper.snapped(point)
        if modifiers.contains(.constrain) {
            let side = max(abs(to.x - from.x), abs(to.y - from.y))
            to = DrawingPoint(x: from.x + (to.x < from.x ? -side : side), y: from.y + (to.y < from.y ? -side : side))
        }
        let box = CGRect(around: [from, to])
        return drawn(
            CGRect(x: box.minX, y: box.minY, width: max(box.width, Self.smallest), height: max(box.height, Self.smallest)),
            snapper.guides(for: CGRect(origin: to.cgPoint, size: .zero)),
        )
    }

    func drawn(_ box: CGRect, _ guides: [Guide]) -> Step {
        let kind: ShapeKind = if case let .shape(kind) = state.tool { kind } else { .rectangle }
        var shape = DrawingShape(id: newID, kind: kind, x: box.minX, y: box.minY, width: box.width, height: box.height)
        if state.tool == .roundedRectangle { shape.radius = 12 }
        return Step(commands: [.insert(.shape(shape), page: page.id, index: .max)], selection: [newID], guides: guides, created: newID)
    }

    /// A click on the first corner closes the polygon. One on the last corner, such as a double click, ends it as an open line.
    func addCorner(at point: DrawingPoint, _ modifiers: Modifiers) -> Step {
        let corners = state.corners, near = max(state.reach, 8) * state.unit
        if let first = corners.first, let last = corners.last {
            if corners.count > 2, point.distance(to: first) <= near { return polygon(corners, isClosed: true) }
            if point.distance(to: last) <= near / 2 { return corners.count > 1 ? polygon(corners, isClosed: false) : Step(selection: [], corners: corners) }
        }
        let snapper = snapper(excluding: [], modifiers)
        let place = modifiers.contains(.constrain) ? straightened(point, from: corners.last, modifiers) : snapper.snapped(point)
        return Step(selection: [], guides: snapper.guides(for: CGRect(origin: place.cgPoint, size: .zero)), corners: corners + [place])
    }

    private func polygon(_ corners: [DrawingPoint], isClosed: Bool) -> Step {
        var shape = FreeformLine.shape(id: newID, through: FreeformLine.limited(corners), isClosed: isClosed)
        shape.isSmooth = false
        // Like any other shape that has an inside.
        if isClosed { shape.fill = DrawingDefaults.fill }
        return Step(commands: [.insert(.shape(shape), page: page.id, index: .max)], selection: [newID], created: newID)
    }

    /// Ends the polygon where it is.
    public static func finishing(_ state: CanvasState) -> Step? {
        guard state.corners.count > 1, let last = state.corners.last else { return nil }
        return CanvasDrag(state, at: last).polygon(state.corners, isClosed: false)
    }

    func drawFreeform(to point: DrawingPoint, isFinal: Bool) -> Step {
        var points = trail + [point]
        // Ending near the start closes the shape.
        let isClosed = points.count > 8 && point.distance(to: start) < 12 * state.unit
        if isClosed { points.removeLast() }
        points = FreeformLine.simplified(points, tolerance: (isFinal ? 1.5 : 0.5) * state.unit)
        points = FreeformLine.limited(points)
        guard points.count >= 2 else { return Step(selection: []) }
        let shape = FreeformLine.shape(id: newID, through: points, isClosed: isClosed)
        return Step(commands: [.insert(.shape(shape), page: page.id, index: .max)], selection: [newID], created: newID)
    }
}
