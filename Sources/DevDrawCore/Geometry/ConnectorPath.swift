import Foundation

public extension Page {
    /// The points a connector runs through, from its start to its end.
    func path(of connector: Connector) -> [DrawingPoint] {
        let starts = candidates(for: connector.from)
        let ends = candidates(for: connector.to)
        // Each end faces what comes next along the line: a bend point, or else the other end.
        let start = Self.closest(starts, to: connector.points.first.map { [$0] } ?? ends)
        let end = Self.closest(ends, to: connector.points.last.map { [$0] } ?? starts)
        return [start].compactMap(\.self) + connector.points + [end].compactMap(\.self)
    }

    /// The places where a connector's end may go: one, or the middle of each side.
    private func candidates(for end: ConnectorEnd) -> [DrawingPoint] {
        func shape(_ id: String) -> DrawingShape? {
            for case let .shape(shape) in objects where shape.id == id { return shape }
            return nil
        }
        switch end.place {
        case let .free(point): return [point]
        case let .fixed(id, at): return shape(id).map { [$0.frame.point(atX: at.x, y: at.y)] } ?? []
        case let .nearestSide(id): return shape(id).map { shape in shape.sides.map { shape.frame.point(atX: $0.x, y: $0.y) } } ?? []
        }
    }

    /// The first of the points with the smallest distance to any of the targets.
    private static func closest(_ points: [DrawingPoint], to targets: [DrawingPoint]) -> DrawingPoint? {
        func distance(_ point: DrawingPoint) -> Double { targets.map { hypot($0.x - point.x, $0.y - point.y) }.min() ?? 0 }
        return points.min { distance($0) < distance($1) }
    }

    /// The space a page takes on screen: a sheet of the standard size, made larger if objects stick out of it.
    var area: RotatedRect {
        var points = [DrawingPoint(x: 0, y: 0), DrawingPoint(x: 1180, y: 820)]
        let margin = 40.0
        for object in objects {
            let found = switch object {
            case let .shape(shape): shape.frame.corners
            case let .connector(connector): path(of: connector)
            }
            for point in found where !(0 ... 1180).contains(point.x) || !(0 ... 820).contains(point.y) {
                points += [DrawingPoint(x: point.x - margin, y: point.y - margin), DrawingPoint(x: point.x + margin, y: point.y + margin)]
            }
        }
        let left = points.map(\.x).reduce(0, min).rounded(.down), right = points.map(\.x).reduce(0, max).rounded(.up)
        let top = points.map(\.y).reduce(0, min).rounded(.down), bottom = points.map(\.y).reduce(0, max).rounded(.up)
        return RotatedRect(x: left, y: top, width: right - left, height: bottom - top, degrees: 0)
    }
}

extension DrawingShape {
    /// How far the slanted sides of a parallelogram lean, as a fraction of its width.
    public static let slant = 0.2

    /// The middle of the left, right, top and bottom side of the outline, as fractions of the frame.
    var sides: [DrawingPoint] {
        let inset = switch kind {
        case .triangle: 0.25
        case .parallelogram: Self.slant / 2
        default: 0.0
        }
        return [(inset, 0.5), (1 - inset, 0.5), (0.5, 0), (0.5, 1)].map { DrawingPoint(x: $0.0, y: $0.1) }
    }
}
