import CoreGraphics
import DevDrawCore

/// What a drawing is drawn on. `DrawingRenderer` decides what goes where; a surface only puts it there.
///
/// There are two: a Core Graphics context, for the screen, PNG and PDF, and SVG text.
@MainActor
protocol DrawingSurface {
    /// Undoes `turn` and `leaveOut` at the end of `body`.
    func separately(_ body: () -> Void)
    /// Turns everything that follows, clockwise.
    func turn(by degrees: Double, about center: CGPoint)
    /// Keeps a rectangle free of everything that follows. `area` must cover all of that.
    func leaveOut(_ box: CGRect, of area: CGRect)
    func fill(_ path: CGPath, _ color: RGBA)
    func stroke(_ path: CGPath, _ color: RGBA, _ stroke: Stroke)
    func draw(_ label: LabelLayout, at origin: CGPoint)
}

extension Stroke {
    /// The lengths of dashes and gaps. Dots are dashes without length and with round ends.
    var dashLengths: [CGFloat] {
        switch dash {
        case .solid: []
        case .dashed: [4 * width, 3 * width]
        case .dotted: [0, 2.5 * width]
        }
    }
}

extension CGColor {
    static func make(_ color: RGBA) -> CGColor { CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha) }
}

/// Draws into a context whose y axis points down.
struct ContextSurface: DrawingSurface {
    let context: CGContext

    func separately(_ body: () -> Void) {
        context.saveGState()
        body()
        context.restoreGState()
    }

    func turn(by degrees: Double, about center: CGPoint) {
        context.translateBy(x: center.x, y: center.y)
        context.rotate(by: degrees * .pi / 180)
        context.translateBy(x: -center.x, y: -center.y)
    }

    func leaveOut(_ box: CGRect, of area: CGRect) {
        context.addRect(area)
        context.addRect(box)
        context.clip(using: .evenOdd)
    }

    func fill(_ path: CGPath, _ color: RGBA) {
        context.addPath(path)
        context.setFillColor(.make(color))
        context.fillPath()
    }

    func stroke(_ path: CGPath, _ color: RGBA, _ stroke: Stroke) {
        context.addPath(path)
        context.setStrokeColor(.make(color))
        context.setLineWidth(stroke.width)
        context.setLineJoin(.round)
        context.setLineCap(stroke.dash == .dotted ? .round : .butt)
        context.setLineDash(phase: 0, lengths: stroke.dashLengths)
        context.strokePath()
    }

    func draw(_ label: LabelLayout, at origin: CGPoint) { label.draw(in: context, at: origin) }
}
