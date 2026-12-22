import CoreGraphics
import Foundation

/// How long the outline of an object is, and how much it covers. In points and square points.
public struct ShapeMeasure: Equatable, Sendable {
    /// The perimeter of a closed outline, or the length of a line.
    public let length: Double
    /// Nil for a line, which covers nothing.
    public let area: Double?

    /// Pieces per curve. Lengths are then right to about five digits. Long paths get fewer, because their curves are short.
    fileprivate static let steps = 64
}

public extension DrawingShape {
    /// The perimeter and area of the outline, without the width of its line. Nil for text, which has no outline.
    var measurement: ShapeMeasure? {
        switch kind {
        case .text: return nil
        case .rectangle, .image:
            let corner = min(radius, min(width, height) / 2)
            return ShapeMeasure(length: 2 * (width + height) - (8 - 2 * .pi) * corner, area: width * height - (4 - .pi) * corner * corner)
        case .ellipse:
            // Ramanujan's second formula. It is far more exact than two decimals show.
            let a = width / 2, b = height / 2, flatness = pow((a - b) / (a + b), 2)
            return ShapeMeasure(length: .pi * (a + b) * (1 + 3 * flatness / (10 + (4 - 3 * flatness).squareRoot())), area: .pi * a * b)
        case .diamond, .triangle, .parallelogram, .cylinder, .path:
            // The first part is the outline. A cylinder has the near edge of its lid as a second one.
            let steps = max(2, min(ShapeMeasure.steps, 8000 / max(1, points.count)))
            guard let outline = outline.polylines(steps: steps).first else { return nil }
            let length = ShapeMeasure.length(of: outline.points, isClosed: outline.isClosed)
            return ShapeMeasure(length: length, area: outline.isClosed ? ShapeMeasure.area(of: outline.points) : nil)
        }
    }
}

public extension Page {
    /// What an object measures. Nil if it has no outline or line.
    func measurement(of object: DrawingObject) -> ShapeMeasure? {
        switch object {
        case let .shape(shape): shape.measurement
        case let .connector(connector): route(of: connector).map { ShapeMeasure(length: ShapeMeasure.length(of: $0), area: nil) }
        }
    }
}

extension ShapeMeasure {
    fileprivate static func length(of points: [DrawingPoint], isClosed: Bool) -> Double {
        let end = isClosed ? points.prefix(1) : []
        return zip(points, points.dropFirst() + end).reduce(0) { $0 + $1.0.distance(to: $1.1) }
    }

    fileprivate static func length(of route: Curve) -> Double {
        route.path.polylines(steps: steps).reduce(0) { $0 + length(of: $1.points, isClosed: $1.isClosed) }
    }

    /// What is filled. Where an outline crosses itself, each place counts once.
    fileprivate static func area(of points: [DrawingPoint]) -> Double {
        let path = CGMutablePath()
        path.addLines(between: points.map(\.cgPoint))
        path.closeSubpath()
        // Holes run the other way round, so they are taken off.
        return abs(path.normalized(using: .winding).polylines().reduce(0) { $0 + signedArea(of: $1.points) })
    }

    static func signedArea(of points: [DrawingPoint]) -> Double {
        guard let first = points.first else { return 0 }
        // Measured from a corner, so that a place far from zero costs no digits.
        return zip(points, points.dropFirst() + [first]).reduce(0) { sum, side in
            let from = side.0 - first, to = side.1 - first
            return sum + from.x * to.y - to.x * from.y
        } / 2
    }
}

public extension MeasureUnit {
    /// A length in this unit, such as `12.5 cm`.
    func text(length: Double) -> String { Self.number(length / points) + " " + symbol }
    /// An area in this unit, such as `3.25 in²`.
    func text(area: Double) -> String { Self.number(area / (points * points)) + " " + symbol + "²" }
    private static func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0 ... 2))) }
}
