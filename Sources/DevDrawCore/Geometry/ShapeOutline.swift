import CoreGraphics

public extension DrawingShape {
    /// The outline before rotation.
    var outline: CGPath {
        let frame = CGRect(x: x, y: y, width: width, height: height)
        switch kind {
        case .rectangle, .text, .image:
            let corner = min(radius, min(width, height) / 2)
            return CGPath(roundedRect: frame, cornerWidth: corner, cornerHeight: corner, transform: nil)
        case .ellipse:
            return CGPath(ellipseIn: frame, transform: nil)
        case .diamond:
            return Self.polygon([(0.5, 0), (1, 0.5), (0.5, 1), (0, 0.5)], in: frame)
        case .triangle:
            return Self.polygon([(0.5, 0), (1, 1), (0, 1)], in: frame)
        case .parallelogram:
            return Self.polygon([(Self.slant, 0), (1, 0), (1 - Self.slant, 1), (0, 1)], in: frame)
        case .cylinder:
            return Self.cylinder(in: frame)
        case .path:
            let path = CGMutablePath()
            let corners = points.map { DrawingPoint(x: x + $0.x * width, y: y + $0.y * height) }
            guard corners.count >= 2 else { return path }
            (isSmooth ? Curve(smooth: corners, isClosed: isClosed) : Curve(lines: corners)).add(to: path)
            if isClosed { path.closeSubpath() }
            return path
        }
    }

    private static func polygon(_ corners: [(x: Double, y: Double)], in frame: CGRect) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: corners.map { CGPoint(x: frame.minX + $0.x * frame.width, y: frame.minY + $0.y * frame.height) })
        path.closeSubpath()
        return path
    }

    /// The body with its curved bottom, then the near edge of the lid.
    private static func cylinder(in frame: CGRect) -> CGPath {
        let lid = min(frame.height / 3, frame.width * 0.3) // height of the lid's ellipse
        let path = CGMutablePath()
        func addArc(y: CGFloat, bulge: CGFloat) {
            // A cubic curve with handles of 4/3 of the bulge reaches exactly that far.
            let control = y + bulge * 4 / 3
            path.addCurve(to: CGPoint(x: path.currentPoint.x == frame.minX ? frame.maxX : frame.minX, y: y),
                          control1: CGPoint(x: path.currentPoint.x, y: control),
                          control2: CGPoint(x: path.currentPoint.x == frame.minX ? frame.maxX : frame.minX, y: control))
        }
        path.move(to: CGPoint(x: frame.minX, y: frame.minY + lid / 2))
        addArc(y: frame.minY + lid / 2, bulge: -lid / 2)
        path.addLine(to: CGPoint(x: frame.maxX, y: frame.maxY - lid / 2))
        addArc(y: frame.maxY - lid / 2, bulge: lid / 2)
        path.closeSubpath()
        path.move(to: CGPoint(x: frame.minX, y: frame.minY + lid / 2))
        addArc(y: frame.minY + lid / 2, bulge: lid / 2)
        return path
    }
}
