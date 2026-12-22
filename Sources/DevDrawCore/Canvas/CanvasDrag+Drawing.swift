import CoreGraphics
import Foundation

/// What an end of a connector holds on to, and how the canvas shows it.
struct Attachment {
    var end: ConnectorEnd
    var target: String?
    var guides: [Guide] = []
    var anchor: DrawingPoint?
}

/// A corner of a shape that is being moved: the shape as a path, the places of all its corners on the page, and which one moves.
struct NodeDrag {
    let shape: DrawingShape
    let nodes: [DrawingPoint]
    let index: Int

    /// Nil for a handle that is not a corner, or a shape without corners.
    init?(_ shape: DrawingShape, _ handle: SelectionHandles.Kind) {
        guard let path = shape.asPath else { return nil }
        var nodes = shape.nodePositions
        switch handle {
        case let .node(index): self.index = index
        case let .newNode(leg):
            nodes.insert(nodes[leg], at: leg + 1) // moved to the pointer before anyone sees it
            index = leg + 1
        default: return nil
        }
        (self.shape, self.nodes) = (path, nodes)
    }
}

/// Drawing connectors and moving their ends and bends.
extension CanvasDrag {
    /// What an end at this point would hold on to: a marked place on a shape, the shape as a whole, or nothing.
    ///
    /// The middle of a shape, or anywhere inside a filled one, holds on to the whole shape. Such an end goes to whichever side faces the other end,
    /// and moves to another side when the shapes move.
    static func attachment(at point: DrawingPoint, in page: Page, _ state: CanvasState, snaps: Bool) -> Attachment {
        let reach = max(state.reach, 8) * state.unit
        guard snaps else { return Attachment(end: ConnectorEnd(.free(point))) }
        for case let .shape(shape) in page.visible.reversed() {
            let places = shape.anchors.map { ($0, shape.frame.point(atX: $0.x, y: $0.y).distance(to: point)) }
            let near = places.min { $0.1 < $1.1 }
            // The middle wins over a marked place that is further away, and has more room in a large shape.
            let middle = shape.center.distance(to: point)
            let isMiddle = middle <= max(reach, 0.15 * min(shape.width, shape.height)) && middle < near?.1 ?? .infinity
            let whole = Attachment(end: ConnectorEnd(.nearestSide(of: shape.id)), target: shape.id, anchor: shape.center)
            if isMiddle { return whole }
            if let near, near.1 <= reach {
                return Attachment(end: ConnectorEnd(.fixed(on: shape.id, at: near.0)), target: shape.id, anchor: shape.frame.point(atX: near.0.x, y: near.0.y))
            }
            if shape.hit(point, tolerance: reach / 2) == .solid { return whole }
        }
        let snapper = Snapper(page, excluding: [], state.snap)
        let place = snapper.snapped(point)
        return Attachment(end: ConnectorEnd(.free(place)), guides: snapper.guides(for: CGRect(origin: place.cgPoint, size: .zero)))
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
        return Step(
            commands: page.changing([connector.id]) { $0 = .connector(connector) }, selection: selection, guides: found.guides, target: found.target,
            anchor: found.anchor,
        )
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

    /// Moves a corner of a shape. A corner near another shape goes onto its corner or outline. One that is dropped on a neighbour goes away, as
    /// long as enough are left.
    func moveNode(_ node: NodeDrag, to point: DrawingPoint, _ modifiers: Modifiers, isFinal: Bool) -> Step {
        let (shape, index) = (node.shape, node.index)
        let snapper = snapper(excluding: [shape.id], modifiers)
        let near = max(state.reach, 8) * state.unit
        let onShape = modifiers.contains(.free) ? nil : page.outlineSnap(near: point, reach: near, excluding: [shape.id])
        let place = onShape?.point ?? snapper.snapped(point)
        var nodes = node.nodes
        nodes[index] = place
        if isFinal, nodes.count > (shape.isClosed ? 3 : 2) {
            let neighbours = [index - 1, index + 1].compactMap { other in
                shape.isClosed ? nodes[(other + nodes.count) % nodes.count] : nodes.indices.contains(other) ? nodes[other] : nil
            }
            if neighbours.contains(where: { $0.distance(to: point) <= 5 * state.unit }) { nodes.remove(at: index) }
        }
        let new = shape.withNodes(nodes)
        return Step(
            commands: page.changing([shape.id]) { $0 = .shape(new) }, selection: selection,
            guides: onShape == nil ? snapper.guides(for: CGRect(origin: place.cgPoint, size: .zero)) : [], target: onShape?.shapeID, anchor: onShape?.point,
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
            commands: [state.inserting(.connector(connector))], selection: [newID],
            guides: found.guides, target: found.target, anchor: found.anchor, created: newID,
        )
    }
}

/// Drawing shapes.
extension CanvasDrag {
    func drawShape(to point: DrawingPoint, _ modifiers: Modifiers) -> Step {
        let snapper = snapper(excluding: [], modifiers)
        var from = snapper.snapped(start)
        // With merging on, a shape that starts on a corner starts exactly there.
        let corner = state.merges && !modifiers.contains(.free) ? page.outlineSnap(near: start, reach: max(state.reach, 8) * state.unit) : nil
        if let corner, corner.isCorner { from = corner.point }
        var to = snapper.snapped(point)
        if modifiers.contains(.constrain) {
            let side = max(abs(to.x - from.x), abs(to.y - from.y))
            to = DrawingPoint(x: from.x + (to.x < from.x ? -side : side), y: from.y + (to.y < from.y ? -side : side))
        }
        let box = CGRect(around: [from, to])
        var step = drawn(
            CGRect(x: box.minX, y: box.minY, width: max(box.width, Self.smallest), height: max(box.height, Self.smallest)),
            snapper.guides(for: CGRect(origin: to.cgPoint, size: .zero)),
        )
        if let corner, corner.isCorner, case let .insert(.shape(shape), _, _)? = step.commands.first,
           let merged = page.merging(shape, drawnAt: [corner.point], tolerance: 0.01)
        {
            step = Step(commands: [merged.command], selection: [merged.id], guides: step.guides, target: merged.id)
        }
        return step
    }

    func drawn(_ box: CGRect, _ guides: [Guide]) -> Step {
        let kind: ShapeKind = if case let .shape(kind) = state.tool { kind } else { .rectangle }
        var shape = DrawingShape(id: newID, kind: kind, x: box.minX, y: box.minY, width: box.width, height: box.height)
        if state.tool == .roundedRectangle { shape.radius = 12 }
        return Step(commands: [state.inserting(.shape(shape))], selection: [newID], guides: guides, created: newID)
    }

    /// A click on the first corner closes the polygon. One on the last corner, such as a double click, ends it as an open line.
    ///
    /// A corner near a shape goes onto its corner or outline, so that the polygon meets it exactly.
    func addCorner(at point: DrawingPoint, _ modifiers: Modifiers) -> Step {
        let corners = state.corners, near = max(state.reach, 8) * state.unit
        if let first = corners.first, let last = corners.last {
            if corners.count > 2, point.distance(to: first) <= near { return polygon(corners, isClosed: true) }
            if point.distance(to: last) <= near / 2 { return corners.count > 1 ? polygon(corners, isClosed: false) : Step(selection: [], corners: corners) }
        }
        let snapper = snapper(excluding: [], modifiers)
        let onShape = modifiers.contains(.free) || modifiers.contains(.constrain) ? nil : page.outlineSnap(near: point, reach: near)
        let place = modifiers.contains(.constrain) ? straightened(point, from: corners.last, modifiers) : onShape?.point ?? snapper.snapped(point)
        return Step(
            selection: [], guides: onShape == nil ? snapper.guides(for: CGRect(origin: place.cgPoint, size: .zero)) : [], target: onShape?.shapeID,
            anchor: onShape?.point, corners: corners + [place],
        )
    }

    private func polygon(_ corners: [DrawingPoint], isClosed: Bool) -> Step {
        let near = max(state.reach, 8) * state.unit
        if !isClosed, state.merges {
            let line = FreeformLine.shape(id: newID, through: FreeformLine.limited(corners), isClosed: false)
            if let merged = page.merging(line: line, through: corners, tolerance: near) { return Step(commands: [merged.command], selection: [merged.id]) }
        }
        if !isClosed, let joined = page.joining(corners, tolerance: near) { return joinedStep(joined.commands, joined.id, near) }
        var shape = FreeformLine.shape(id: newID, through: FreeformLine.limited(corners), isClosed: isClosed)
        shape.isSmooth = false
        // Like any other shape that has an inside.
        if isClosed { shape.fill = DrawingDefaults.fill }
        if isClosed, state.merges, let merged = page.merging(shape, drawnAt: corners, tolerance: near) {
            return Step(commands: [merged.command], selection: [merged.id])
        }
        return Step(commands: [state.inserting(.shape(shape))], selection: [newID], created: newID)
    }

    /// A line that was drawn on to its other end is a closed polygon, which merges like one that was drawn in one go.
    private func joinedStep(_ commands: [EditCommand], _ id: String, _ near: Double) -> Step {
        let page = state.drawing.applying(commands).page(state.pageID)
        if state.merges, case let .shape(shape)? = page.objects.first(where: { $0.id == id }), shape.canMerge {
            for other in page.shapes(touching: shape.nodePositions, tolerance: near) where other.id != id {
                if let merged = page.merging([id, other.id]) { return Step(commands: commands + merged.commands, selection: [merged.id]) }
            }
        }
        return Step(commands: commands, selection: [id])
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
        return Step(commands: [state.inserting(.shape(shape))], selection: [newID], created: newID)
    }
}
