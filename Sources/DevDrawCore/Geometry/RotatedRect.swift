import Foundation

/// A rectangle turned about its centre. Positive angles turn clockwise, because y points down.
public struct RotatedRect: Equatable, Sendable {
    public let x, y, width, height, degrees: Double

    public init(x: Double, y: Double, width: Double, height: Double, degrees: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.degrees = degrees
    }

    /// A place given as fractions of the width and height, after turning.
    public func point(atX fractionX: Double, y fractionY: Double) -> DrawingPoint {
        let angle = degrees * .pi / 180
        let dx = (fractionX - 0.5) * width
        let dy = (fractionY - 0.5) * height
        return DrawingPoint(x: x + width / 2 + dx * cos(angle) - dy * sin(angle), y: y + height / 2 + dx * sin(angle) + dy * cos(angle))
    }

    public var corners: [DrawingPoint] { [(0, 0), (1, 0), (1, 1), (0, 1)].map { point(atX: $0.0, y: $0.1) } }

    public func contains(x pointX: Double, y pointY: Double) -> Bool {
        let angle = -degrees * .pi / 180
        let dx = pointX - (x + width / 2)
        let dy = pointY - (y + height / 2)
        let localX = dx * cos(angle) - dy * sin(angle)
        let localY = dx * sin(angle) + dy * cos(angle)
        return abs(localX) <= width / 2 && abs(localY) <= height / 2
    }
}
