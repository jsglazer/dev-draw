import CoreGraphics
import Foundation

public extension DrawingPoint {
    static func + (left: Self, right: Self) -> Self { Self(x: left.x + right.x, y: left.y + right.y) }
    static func - (left: Self, right: Self) -> Self { Self(x: left.x - right.x, y: left.y - right.y) }
    static func * (point: Self, factor: Double) -> Self { Self(x: point.x * factor, y: point.y * factor) }
    var length: Double { hypot(x, y) }
    func dot(_ other: Self) -> Double { x * other.x + y * other.y }
    func distance(to other: Self) -> Double { (self - other).length }
    /// To the nearest place on a straight line between two points.
    internal func distance(toLineFrom start: Self, to end: Self) -> Double {
        let along = end - start
        let part = along.dot(along) > 0 ? min(1, max(0, (self - start).dot(along) / along.dot(along))) : 0
        return (start + along * part).distance(to: self)
    }

    /// Nil for the zero vector.
    var normalized: Self? { length > 1e-9 ? self * (1 / length) : nil }

    func turned(by degrees: Double, about center: Self) -> Self {
        let angle = degrees * .pi / 180, offset = self - center
        return center + Self(x: offset.x * cos(angle) - offset.y * sin(angle), y: offset.x * sin(angle) + offset.y * cos(angle))
    }

    var cgPoint: CGPoint { CGPoint(x: x, y: y) }
    init(_ point: CGPoint) { self.init(x: point.x, y: point.y) }
}

/// An open line of straight and curved pieces.
public struct Curve: Equatable, Sendable {
    public struct Segment: Equatable, Sendable {
        /// The handles of a cubic curve. Nil for a straight piece.
        var controls: Controls?
        var end: DrawingPoint
        /// Which stretch between two given points this piece belongs to. A right-angled route has several pieces per stretch.
        let leg: Int
    }

    struct Controls: Equatable { var first, second: DrawingPoint }

    public private(set) var start: DrawingPoint
    public private(set) var segments: [Segment] = []

    init(start: DrawingPoint) { self.start = start }

    init(lines points: [DrawingPoint]) {
        start = points[0]
        for (leg, point) in points.dropFirst().enumerated() { addLine(to: point, leg: leg) }
    }

    /// A smooth line through all points.
    /// - Parameters:
    ///   - leaving: the direction in which the line starts. Nil lets it start towards the next point.
    ///   - arriving: the direction from which the line comes in, pointing away from the end.
    init(smooth points: [DrawingPoint], isClosed: Bool = false, leaving: DrawingPoint? = nil, arriving: DrawingPoint? = nil) {
        self.init(start: points[0])
        let count = points.count
        guard count > 2 || leaving != nil || arriving != nil else {
            for point in points.dropFirst() { addLine(to: point, leg: 0) }
            return
        }
        func tangent(_ index: Int) -> DrawingPoint? {
            if isClosed { return (points[(index + 1) % count] - points[(index + count - 1) % count]).normalized }
            if index == 0 { return leaving }
            if index == count - 1 { return arriving.map { $0 * -1 } }
            return (points[index + 1] - points[index - 1]).normalized
        }
        for leg in 0 ..< (isClosed ? count : count - 1) {
            let from = points[leg], to = points[(leg + 1) % count]
            let reach = from.distance(to: to) * (count == 2 ? 0.5 : 1.0 / 3)
            var first = tangent(leg).map { from + $0 * reach }
            let second = tangent((leg + 1) % count).map { to - $0 * reach } ?? (first ?? from) + (to - (first ?? from)) * 0.5
            first = first ?? from + (second - from) * 0.5
            segments.append(Segment(controls: Controls(first: first ?? from, second: second), end: to, leg: leg))
        }
    }

    mutating func addLine(to point: DrawingPoint, leg: Int) { segments.append(Segment(end: point, leg: leg)) }

    public var end: DrawingPoint { segments.last?.end ?? start }

    /// Adds the line to a path. A closed one goes on to its start.
    func add(to path: CGMutablePath) {
        path.move(to: start.cgPoint)
        for segment in segments {
            if let controls = segment.controls {
                path.addCurve(to: segment.end.cgPoint, control1: controls.first.cgPoint, control2: controls.second.cgPoint)
            } else {
                path.addLine(to: segment.end.cgPoint)
            }
        }
    }

    public var path: CGPath {
        let path = CGMutablePath()
        add(to: path)
        return path
    }

    // MARK: Ends

    /// The direction in which the line reaches its end.
    public var endDirection: DrawingPoint? { Self.direction(of: segments.reversed(), start: start) }

    /// The same line from its end to its start. Its `leg` numbers stay with the pieces.
    public var reversed: Curve {
        var curve = Curve(start: end)
        for index in segments.indices.reversed() {
            let segment = segments[index]
            let controls = segment.controls.map { Controls(first: $0.second, second: $0.first) }
            curve.segments.append(Segment(controls: controls, end: index == 0 ? start : segments[index - 1].end, leg: segment.leg))
        }
        return curve
    }

    private static func direction(of reversed: [Segment], start: DrawingPoint) -> DrawingPoint? {
        guard let last = reversed.first else { return nil }
        let before = reversed.dropFirst().map(\.end) + [start]
        for point in [last.controls?.second, last.controls?.first].compactMap(\.self) + before {
            if let direction = (last.end - point).normalized { return direction }
        }
        return nil
    }

    /// Moves the end back along the line's own direction, to make room for an arrowhead.
    public func shortened(by distance: Double) -> Curve {
        guard var last = segments.last, let direction = endDirection else { return self }
        let before = segments.dropLast().last?.end ?? start
        // A straight piece cannot become shorter than nothing.
        let shift = direction * (last.controls == nil ? min(distance, last.end.distance(to: before)) : distance)
        last.end = DrawingPoint(x: last.end.x - shift.x, y: last.end.y - shift.y)
        if let controls = last.controls { last.controls = Controls(first: controls.first, second: controls.second - shift) }
        var curve = self
        curve.segments[segments.count - 1] = last
        return curve
    }

    // MARK: Measuring

    /// Points along the line that are close enough together to measure it.
    var samples: [(point: DrawingPoint, leg: Int)] {
        var from = start
        var found = [(start, 0)]
        for segment in segments {
            if let controls = segment.controls {
                let steps = 24
                for step in 1 ... steps {
                    let after = Double(step) / Double(steps), before = 1 - after
                    let begin = from * (before * before * before) + controls.first * (3 * before * before * after)
                    let finish = controls.second * (3 * before * after * after) + segment.end * (after * after * after)
                    found.append((begin + finish, segment.leg))
                }
            } else {
                found.append((segment.end, segment.leg))
            }
            from = segment.end
        }
        return found
    }

    /// Halfway along the line.
    public var middle: DrawingPoint { Self.middle(of: samples.map(\.point)) }

    /// Halfway along one stretch between two given points.
    func middle(ofLeg leg: Int) -> DrawingPoint? {
        let samples = samples
        guard let first = samples.indices.dropFirst().first(where: { samples[$0].leg == leg }),
              let last = samples.lastIndex(where: { $0.leg == leg }) else { return nil }
        return Self.middle(of: samples[first - 1 ... max(first, last)].map(\.point))
    }

    private static func middle(of points: [DrawingPoint]) -> DrawingPoint {
        let lengths = zip(points, points.dropFirst()).map { $0.distance(to: $1) }
        var left = lengths.reduce(0, +) / 2
        for (index, length) in lengths.enumerated() {
            if left <= length, length > 0 { return points[index] + (points[index + 1] - points[index]) * (left / length) }
            left -= length
        }
        return points[0]
    }

    func distance(to point: DrawingPoint) -> Double {
        let points = samples.map(\.point)
        guard points.count > 1 else { return start.distance(to: point) }
        return zip(points, points.dropFirst()).map { point.distance(toLineFrom: $0, to: $1) }.min() ?? .infinity
    }

    /// The smallest upright rectangle around the line.
    public var bounds: CGRect { CGRect(around: samples.map(\.point)) }
}

extension CGRect {
    /// The smallest upright rectangle around some points.
    init(around points: [DrawingPoint]) {
        let left = points.map(\.x).min() ?? 0, right = points.map(\.x).max() ?? 0
        let top = points.map(\.y).min() ?? 0, bottom = points.map(\.y).max() ?? 0
        self.init(x: left, y: top, width: right - left, height: bottom - top)
    }
}
