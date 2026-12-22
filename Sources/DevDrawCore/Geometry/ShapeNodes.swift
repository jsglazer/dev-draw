import CoreGraphics
import Foundation

/// The corners of shapes, as the node tool, snapping and merging see them.
public extension DrawingShape {
    /// The corners that the node tool can move, as fractions of the frame, or nil for a shape that has none to move.
    ///
    /// Moving one turns the shape into a `path` with these points. An ellipse becomes a smooth path through eight points on it.
    var nodes: [DrawingPoint]? {
        if kind == .path { return points }
        let corners: [(Double, Double)]? = switch kind {
        case .rectangle: [(0, 0), (1, 0), (1, 1), (0, 1)]
        case .diamond: [(0.5, 0), (1, 0.5), (0.5, 1), (0, 0.5)]
        case .triangle: [(0.5, 0), (1, 1), (0, 1)]
        case .parallelogram: [(Self.slant, 0), (1, 0), (1 - Self.slant, 1), (0, 1)]
        case .ellipse: (0 ..< 8).map { step in
                let angle = Double(step) * .pi / 4
                return (0.5 + 0.5 * cos(angle), 0.5 + 0.5 * sin(angle))
            }
        case .path, .cylinder, .text, .image: nil
        }
        return corners?.map { DrawingPoint(x: $0.0, y: $0.1) }
    }

    /// The nodes on the page, after rotation.
    var nodePositions: [DrawingPoint] { (nodes ?? []).map { frame.point(atX: $0.x, y: $0.y) } }

    /// Whether the line through the nodes goes on from the last to the first.
    var nodesAreClosed: Bool { kind != .path || isClosed }

    /// The same shape as a `path` through its nodes, with the same looks, or nil if it has no nodes. A path is returned as it is.
    var asPath: DrawingShape? {
        if kind == .path { return self }
        guard let nodes else { return nil }
        var path = DrawingShape(id: id, kind: .path, x: x, y: y, width: width, height: height)
        (path.rotation, path.points, path.isClosed, path.isSmooth) = (rotation, nodes, true, kind == .ellipse)
        path.name = name
        (path.fill, path.stroke, path.label, path.verticalAlignment, path.padding, path.group, path.layer, path.extra) = (
            fill, stroke, label, verticalAlignment, padding, group, layer, extra,
        )
        return path
    }

    /// A path with its nodes at new places on the page. The angle stays, and the frame becomes the smallest one around them.
    func withNodes(_ positions: [DrawingPoint]) -> DrawingShape {
        guard var shape = asPath, !positions.isEmpty else { return self }
        let center = center
        let local = positions.map { $0.turned(by: -rotation, about: center) }
        let box = CGRect(around: local)
        // A level or upright line still needs a frame with some size.
        let width = max(box.width, 1), height = max(box.height, 1)
        let middle = DrawingPoint(x: box.minX + width / 2, y: box.minY + height / 2).turned(by: rotation, about: center)
        (shape.x, shape.y, shape.width, shape.height) = (middle.x - width / 2, middle.y - height / 2, width, height)
        shape.points = local.map { DrawingPoint(x: ($0.x - box.minX) / width, y: ($0.y - box.minY) / height) }
        return shape
    }

    /// The outline on the page, after rotation.
    var placedOutline: CGPath {
        guard rotation != 0 else { return outline }
        let center = center
        var transform = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: rotation * .pi / 180).translatedBy(x: -center.x, y: -center.y)
        return outline.copy(using: &transform) ?? outline
    }

    /// Places that corners snap to first: the nodes, or the corners of the frame of a shape without nodes.
    internal var snapCorners: [DrawingPoint] { nodes == nil ? frame.corners : nodePositions }

    /// The two loose ends of an open path on the page, or nil for anything else.
    internal var looseEnds: (first: DrawingPoint, last: DrawingPoint)? {
        guard kind == .path, !isClosed, let first = nodePositions.first, let last = nodePositions.last else { return nil }
        return (first, last)
    }
}

/// A point that something was snapped to on the outline of a shape.
struct OutlineSnap: Equatable {
    let point: DrawingPoint
    let shapeID: String
    /// Whether it is a corner rather than a place along a side.
    let isCorner: Bool
}

extension Page {
    /// The nearest corner of a shape within reach, or else the nearest place on an outline. Shapes in front come first.
    func outlineSnap(near point: DrawingPoint, reach: Double, excluding ids: Set<String> = []) -> OutlineSnap? {
        let objects = visible
        var best: (snap: OutlineSnap, distance: Double)?
        for case let .shape(shape) in objects.reversed() where !ids.contains(shape.id) {
            for corner in shape.snapCorners {
                let distance = corner.distance(to: point)
                if distance <= reach, distance < best?.distance ?? .infinity {
                    best = (OutlineSnap(point: corner, shapeID: shape.id, isCorner: true), distance)
                }
            }
        }
        if let best { return best.snap }
        for case let .shape(shape) in objects.reversed() where !ids.contains(shape.id) {
            guard shape.bounds.insetBy(dx: -reach, dy: -reach).contains(point.cgPoint) else { continue }
            for line in shape.placedOutline.polylines() {
                let points = line.isClosed ? line.points + line.points.prefix(1) : line.points
                for (from, to) in zip(points, points.dropFirst()) {
                    let near = point.nearest(onLineFrom: from, to: to), distance = near.distance(to: point)
                    if distance <= reach, distance < best?.distance ?? .infinity {
                        best = (OutlineSnap(point: near, shapeID: shape.id, isCorner: false), distance)
                    }
                }
            }
        }
        return best?.snap
    }
}

extension DrawingPoint {
    /// The nearest place on a straight line between two points.
    func nearest(onLineFrom start: Self, to end: Self) -> Self {
        let along = end - start
        let part = along.dot(along) > 0 ? min(1, max(0, (self - start).dot(along) / along.dot(along))) : 0
        return start + along * part
    }
}

extension CGPath {
    /// The path as straight lines, one list for each part. Curves are cut into `steps` pieces each. A closed part does not repeat its first point.
    func polylines(steps: Int = 8) -> [(points: [DrawingPoint], isClosed: Bool)] {
        var lines: [(points: [DrawingPoint], isClosed: Bool)] = []
        var current: [DrawingPoint] = []
        func finish(closed: Bool) {
            var points = current
            if closed, points.count > 1, let first = points.first, let last = points.last, first.distance(to: last) < 1e-6 { points.removeLast() }
            if points.count > 1 { lines.append((points, closed)) }
            current = []
        }
        applyWithBlock { pointer in
            let element = pointer.pointee
            let given = element.points
            let from = current.last ?? DrawingPoint(x: 0, y: 0)
            switch element.type {
            case .moveToPoint:
                finish(closed: false)
                current = [DrawingPoint(given[0])]
            case .addLineToPoint:
                current.append(DrawingPoint(given[0]))
            case .addQuadCurveToPoint:
                let control = DrawingPoint(given[0]), end = DrawingPoint(given[1])
                for step in 1 ... steps {
                    let part = Double(step) / Double(steps), rest = 1 - part
                    current.append(from * (rest * rest) + control * (2 * rest * part) + end * (part * part))
                }
            case .addCurveToPoint:
                let first = DrawingPoint(given[0]), second = DrawingPoint(given[1]), end = DrawingPoint(given[2])
                for step in 1 ... steps {
                    let part = Double(step) / Double(steps), rest = 1 - part
                    current.append(
                        from * (rest * rest * rest) + first * (3 * rest * rest * part) + second * (3 * rest * part * part) + end * (part * part * part),
                    )
                }
            case .closeSubpath:
                let start = current.first
                finish(closed: true)
                // Lines after a close start again where the part began.
                if let start { current = [start] }
            @unknown default: break
            }
        }
        finish(closed: false)
        return lines
    }
}
