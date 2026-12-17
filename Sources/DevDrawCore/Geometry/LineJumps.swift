import CoreGraphics
import Foundation

/// Where connectors cross, and lines that hop over those places.
public extension Curve {
    /// The size of a jump: the distance from a crossing to where the line leaves itself.
    static func jumpRadius(strokeWidth: Double) -> Double { max(4, 2 + 2 * strokeWidth) }

    /// The places where this line crosses others, on its straight pieces, in order along the line.
    ///
    /// Crossings closer than `margin` to an end of either line are left out, such as two lines that leave the same corner, and so is each one
    /// closer than twice the margin to the one before.
    func crossings(over others: [Curve], margin: Double) -> [DrawingPoint] {
        var found: [(point: DrawingPoint, along: Double)] = []
        var from = start, travelled = 0.0
        for segment in segments {
            defer {
                travelled += from.distance(to: segment.end)
                from = segment.end
            }
            guard segment.controls == nil else { continue }
            let to = segment.end
            for other in others {
                let points = other.samples.map(\.point)
                for (start, end) in zip(points, points.dropFirst()) {
                    guard let place = Self.intersection(from, to, start, end) else { continue }
                    let ends = [self.start, self.end, other.start, other.end]
                    guard ends.allSatisfy({ $0.distance(to: place) > margin }), place.distance(to: from) > margin, place.distance(to: to) > margin
                    else { continue }
                    found.append((place, travelled + from.distance(to: place)))
                }
            }
        }
        var kept: [(point: DrawingPoint, along: Double)] = []
        for crossing in found.sorted(by: { $0.along < $1.along }) where kept.last.map({ crossing.along - $0.along > 2 * margin }) ?? true {
            kept.append(crossing)
        }
        return kept.map(\.point)
    }

    /// The line as a path, with a jump of the given size at each crossing that lies on one of its straight pieces.
    func path(jumping crossings: [DrawingPoint], radius: Double, style: LineJump) -> CGPath {
        guard style != .none, !crossings.isEmpty else { return path }
        let path = CGMutablePath()
        path.move(to: start.cgPoint)
        var from = start
        for segment in segments {
            defer { from = segment.end }
            if let controls = segment.controls {
                path.addCurve(to: segment.end.cgPoint, control1: controls.first.cgPoint, control2: controls.second.cgPoint)
                continue
            }
            guard let direction = (segment.end - from).normalized else {
                path.addLine(to: segment.end.cgPoint)
                continue
            }
            let length = from.distance(to: segment.end)
            let here = crossings.map { ($0, ($0 - from).dot(direction)) }
                .filter { $0.0.distance(toLineFrom: from, to: segment.end) < 0.01 && $0.1 > radius && $0.1 < length - radius }
                .sorted { $0.1 < $1.1 }
            // Up the page, or to the left of an upright line.
            var up = DrawingPoint(x: direction.y, y: -direction.x)
            if up.y > 1e-9 || (abs(up.y) <= 1e-9 && up.x > 0) { up = DrawingPoint(x: -up.x, y: -up.y) }
            for (center, _) in here {
                let before = center - direction * radius, after = center + direction * radius
                path.addLine(to: before.cgPoint)
                switch style {
                case .arc:
                    // Two quarter circles, each a cubic curve.
                    let handle = radius * 0.5523, top = center + up * radius
                    path.addCurve(to: top.cgPoint, control1: (before + up * handle).cgPoint, control2: (top - direction * handle).cgPoint)
                    path.addCurve(to: after.cgPoint, control1: (top + direction * handle).cgPoint, control2: (after + up * handle).cgPoint)
                case .gap, .none:
                    path.move(to: after.cgPoint)
                }
            }
            path.addLine(to: segment.end.cgPoint)
        }
        return path
    }

    /// Where two straight pieces cross, or nil if they do not, or run side by side.
    private static func intersection(_ start: DrawingPoint, _ end: DrawingPoint, _ otherStart: DrawingPoint, _ otherEnd: DrawingPoint) -> DrawingPoint? {
        let first = end - start, second = otherEnd - otherStart
        let denominator = first.x * second.y - first.y * second.x
        guard abs(denominator) > 1e-9 else { return nil }
        let offset = otherStart - start
        let along = (offset.x * second.y - offset.y * second.x) / denominator
        let alongOther = (offset.x * first.y - offset.y * first.x) / denominator
        guard (0 ... 1).contains(along), (0 ... 1).contains(alongOther) else { return nil }
        return start + first * along
    }
}
