import CoreGraphics
import Foundation

public extension Page {
    /// The line of a connector, from its start to its end. Nil if an end has nothing to hold on to.
    func route(of connector: Connector) -> Curve? {
        // An end that is attached to a whole shape faces what comes next along the line: a bend point, or else the other end.
        guard let towardEnd = connector.points.first ?? reference(of: connector.to),
              let towardStart = connector.points.last ?? reference(of: connector.from),
              let start = connection(for: connector.from, toward: towardEnd),
              let end = connection(for: connector.to, toward: towardStart) else { return nil }
        let points = [start.point] + connector.points + [end.point]
        return switch connector.routing {
        case .straight: Curve(lines: points)
        case .elbow: ElbowRouter.route(points, leaving: start.outward, arriving: end.outward)
        case .curved: Curve(smooth: points, leaving: start.outward, arriving: end.outward)
        }
    }

    internal func shape(_ id: String) -> DrawingShape? {
        for case let .shape(shape) in objects where shape.id == id { return shape }
        return nil
    }

    /// What the other end aims at: its point, or the middle of its shape.
    private func reference(of end: ConnectorEnd) -> DrawingPoint? {
        switch end.place {
        case let .free(point): point
        case let .fixed(id, at): shape(id).map { $0.frame.point(atX: at.x, y: at.y) }
        case let .nearestSide(id): shape(id)?.center
        }
    }

    private func connection(for end: ConnectorEnd, toward target: DrawingPoint) -> ConnectionPoint? {
        switch end.place {
        case let .free(point): ConnectionPoint(point: point, outward: nil)
        case let .fixed(id, at): shape(id)?.connectionPoint(at: at)
        case let .nearestSide(id): shape(id)?.connectionPoint(toward: target)
        }
    }
}

/// Where a connector touches a shape, and which way is out of the shape there.
struct ConnectionPoint {
    let point: DrawingPoint
    /// One unit long. Nil for a free end or a place deep inside a shape.
    let outward: DrawingPoint?
}

extension DrawingShape {
    /// How far the slanted sides of a parallelogram lean, as a fraction of its width.
    static let slant = 0.2

    /// The middle of the left, right, top and bottom side of the outline, as fractions of the frame. A path has its points instead.
    var sides: [DrawingPoint] {
        if kind == .path { return points }
        let inset = switch kind {
        case .triangle: 0.25
        case .parallelogram: Self.slant / 2
        default: 0.0
        }
        return [(inset, 0.5), (1 - inset, 0.5), (0.5, 0), (0.5, 1)].map { DrawingPoint(x: $0.0, y: $0.1) }
    }

    /// The marked places where a connector can be fixed, as fractions of the frame: the sides and the corners that are on the outline.
    var anchors: [DrawingPoint] {
        let corners: [(Double, Double)] = switch kind {
        case .rectangle, .text, .image: [(0, 0), (1, 0), (1, 1), (0, 1)]
        case .triangle: [(0, 1), (1, 1)]
        case .parallelogram: [(Self.slant, 0), (1, 0), (1 - Self.slant, 1), (0, 1)]
        case .ellipse, .diamond, .cylinder, .path: []
        }
        return sides + corners.map { DrawingPoint(x: $0.0, y: $0.1) }
    }

    /// Where a line from the middle of the shape towards a point leaves it: the middle of the side it goes through.
    ///
    /// A path has no sides of its own, so there the line ends where it crosses the outline.
    func connectionPoint(toward target: DrawingPoint) -> ConnectionPoint {
        let center = center
        if kind == .path { return pathConnection(toward: target) }
        let local = target.turned(by: -rotation, about: center) - center
        // Compared with the frame's own proportions, so that the diagonals of the frame divide the four sides.
        let isLevel = abs(local.x) * height >= abs(local.y) * width
        let sides = sides
        let side = isLevel ? (local.x < 0 ? sides[0] : sides[1]) : (local.y < 0 ? sides[2] : sides[3])
        return connectionPoint(at: side)
    }

    private func pathConnection(toward target: DrawingPoint) -> ConnectionPoint {
        let center = center, ray = target - center
        var best: (point: DrawingPoint, outward: DrawingPoint, along: Double)?
        if ray.length > 1e-9 {
            for line in placedOutline.polylines() {
                let points = line.isClosed ? line.points + line.points.prefix(1) : line.points
                for (from, to) in zip(points, points.dropFirst()) {
                    guard let along = Self.crossing(from: center, direction: ray, with: from, to), along > 0 else { continue }
                    // The last crossing towards the target, so that the line does not cut through the shape.
                    guard along > best?.along ?? -.infinity, var normal = DrawingPoint(x: to.y - from.y, y: from.x - to.x).normalized else { continue }
                    if normal.dot(ray) < 0 { normal = DrawingPoint(x: -normal.x, y: -normal.y) }
                    best = (center + ray * along, normal, along)
                }
            }
        }
        if let best { return ConnectionPoint(point: best.point, outward: best.outward) }
        // An open line that the ray misses: its corner nearest the target.
        let nearest = nodePositions.min { $0.distance(to: target) < $1.distance(to: target) } ?? center
        return ConnectionPoint(point: nearest, outward: nil)
    }

    /// How far along a ray, in lengths of its direction, it crosses a straight piece. Nil if it does not.
    private static func crossing(from origin: DrawingPoint, direction: DrawingPoint, with start: DrawingPoint, _ end: DrawingPoint) -> Double? {
        let side = end - start
        let denominator = direction.x * side.y - direction.y * side.x
        guard abs(denominator) > 1e-12 else { return nil }
        let offset = start - origin
        let along = (offset.x * side.y - offset.y * side.x) / denominator
        let part = (offset.x * direction.y - offset.y * direction.x) / denominator
        return (-1e-9 ... 1 + 1e-9).contains(part) ? along : nil
    }

    /// The marked places on the page, after rotation.
    public var anchorPositions: [DrawingPoint] { anchors.map { frame.point(atX: $0.x, y: $0.y) } }

    func connectionPoint(at place: DrawingPoint) -> ConnectionPoint {
        let depths = [(place.x, -1.0, 0.0), (1 - place.x, 1, 0), (place.y, 0, -1), (1 - place.y, 0, 1)]
        let angle = rotation * .pi / 180
        let outward = depths.min { $0.0 < $1.0 }.flatMap { depth, x, y in
            depth > 0.3 ? nil : DrawingPoint(x: x * cos(angle) - y * sin(angle), y: x * sin(angle) + y * cos(angle))
        }
        return ConnectionPoint(point: frame.point(atX: place.x, y: place.y), outward: outward)
    }
}

/// Finds lines that run only horizontally and vertically.
enum ElbowRouter {
    /// How far a line goes straight out of a shape before it turns.
    private static let stub = 20.0

    static func route(_ points: [DrawingPoint], leaving: DrawingPoint?, arriving: DrawingPoint?) -> Curve {
        var curve = Curve(start: points[0])
        // Each stretch carries on in the direction of the one before it where it can.
        var heading: DrawingPoint?
        for leg in 0 ..< points.count - 1 {
            let isFirst = leg == 0, isLast = leg == points.count - 2
            let corners = route(
                from: points[leg], leaving: isFirst ? leaving.map(axis) : nil, heading: heading,
                to: points[leg + 1], arriving: isLast ? arriving.map(axis) : nil,
            )
            for corner in corners { curve.addLine(to: corner, leg: leg) }
            let end = ([points[leg]] + corners).suffix(2)
            if let from = end.first, let to = end.last, from != to { heading = axis(to - from) }
        }
        return curve
    }

    /// The nearest of the four directions.
    private static func axis(_ direction: DrawingPoint) -> DrawingPoint {
        // A little more weight for horizontal makes 45° a clear case.
        abs(direction.x) * 1.000001 >= abs(direction.y) ? DrawingPoint(x: direction.x < 0 ? -1 : 1, y: 0) : DrawingPoint(x: 0, y: direction.y < 0 ? -1 : 1)
    }

    private static func route(
        from start: DrawingPoint, leaving: DrawingPoint?, heading: DrawingPoint?, to end: DrawingPoint, arriving: DrawingPoint?,
    ) -> [DrawingPoint] {
        var length = stub
        if let leaving, let arriving, leaving == arriving * -1 {
            // Two sides that face each other share the gap between them.
            let gap = (end - start).dot(leaving)
            if gap > 0 { length = min(stub, gap / 2) }
        }
        let from = leaving.map { start + $0 * length } ?? start
        let to = arriving.map { end + $0 * length } ?? end
        let middle = (from + to) * 0.5
        let detour = 3 * stub
        // Of equally good ways the first one wins, so turning halfway comes first.
        var ways: [[DrawingPoint]] = []
        for x in [middle.x, min(from.x, to.x) - detour, max(from.x, to.x) + detour] { ways.append([DrawingPoint(x: x, y: from.y), DrawingPoint(x: x, y: to.y)])
        }
        for y in [middle.y, min(from.y, to.y) - detour, max(from.y, to.y) + detour] { ways.append([DrawingPoint(x: from.x, y: y), DrawingPoint(x: to.x, y: y)])
        }
        ways += [[DrawingPoint(x: to.x, y: from.y)], [DrawingPoint(x: from.x, y: to.y)]]
        let lead = (leaving ?? heading).map { [start - $0] } ?? []
        let routes = ways.map { cleaned(lead + [start, from] + $0 + [to, end]) }
        func cost(_ route: [DrawingPoint]) -> (Int, Int, Double) {
            let steps = zip(route, route.dropFirst()).map { $1 - $0 }
            let turnsBack = zip(steps, steps.dropFirst()).count { $0.dot($1) < 0 }
            return (turnsBack, steps.count, steps.reduce(0) { $0 + $1.length })
        }
        let best = routes.min { cost($0) < cost($1) } ?? [start, end]
        // The lead is merged with the first stretch if that runs the same way, so cut everything up to the start.
        let begin = best.firstIndex(of: start)
        let rest = Array(best.dropFirst(begin.map { $0 + 1 } ?? lead.count))
        return rest.isEmpty ? [end] : rest
    }

    /// Without repeated points, and without points in the middle of a straight stretch.
    private static func cleaned(_ points: [DrawingPoint]) -> [DrawingPoint] {
        var out: [DrawingPoint] = []
        for point in points where out.last.map({ $0.distance(to: point) > 0.001 }) ?? true {
            if out.count >= 2 {
                let before = out[out.count - 1] - out[out.count - 2], after = point - out[out.count - 1]
                if before.x * after.y == before.y * after.x, before.dot(after) > 0 { out.removeLast() }
            }
            out.append(point)
        }
        return out
    }
}
