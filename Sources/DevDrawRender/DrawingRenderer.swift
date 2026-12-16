import CoreGraphics
import DevDrawCore

/// Draws a page into a context whose y axis points down.
@MainActor
public final class DrawingRenderer {
    /// The label a text view is showing at the moment. The renderer leaves it out and draws its shape upright.
    public struct EditedLabel {
        let shapeID: String
        let hasWideEquation: Bool

        public init(shapeID: String, hasWideEquation: Bool) {
            self.shapeID = shapeID
            self.hasWideEquation = hasWideEquation
        }
    }

    private struct LayoutKey: Hashable {
        let text: String
        let style: LabelStyle
        let width: CGFloat
    }

    private static let paper = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    private static let warning = CGColor(srgbRed: 0.9, green: 0.49, blue: 0.05, alpha: 1)
    /// The width at which the label of a connector wraps.
    nonisolated static let connectorLabelWidth: CGFloat = 160

    private var layouts: [LayoutKey: LabelLayout] = [:]
    private var usedLayouts: Set<LayoutKey> = []

    public init() {}

    public func draw(_ page: Page, editing: EditedLabel? = nil, in context: CGContext) {
        let area = page.area
        context.setFillColor(Self.paper)
        context.fill(CGRect(x: area.x, y: area.y, width: area.width, height: area.height))
        usedLayouts = []
        for object in page.objects {
            context.saveGState()
            switch object {
            case let .shape(shape): draw(shape, editing: editing?.shapeID == shape.id ? editing : nil, in: context)
            case let .connector(connector): draw(connector, along: page.path(of: connector).map { CGPoint(x: $0.x, y: $0.y) }, in: context)
            }
            context.restoreGState()
        }
        layouts = layouts.filter { usedLayouts.contains($0.key) }
    }

    // MARK: Shapes

    private func draw(_ shape: DrawingShape, editing: EditedLabel?, in context: CGContext) {
        if editing == nil, shape.rotation != 0 {
            let center = CGPoint(x: shape.x + shape.width / 2, y: shape.y + shape.height / 2)
            context.translateBy(x: center.x, y: center.y)
            context.rotate(by: shape.rotation * .pi / 180)
            context.translateBy(x: -center.x, y: -center.y)
        }
        let outline = shape.outline
        if let fill = shape.fill {
            context.addPath(outline)
            context.setFillColor(.make(fill))
            context.fillPath()
        }
        stroke(outline, shape.stroke, in: context)
        if let editing {
            if editing.hasWideEquation { drawWarning(on: shape, in: context) }
            return
        }
        guard let layout = layout(for: shape.label, width: shape.textWidth) else { return }
        let origin = shape.textOrigin(height: layout.geometry.height)
        layout.draw(in: context, at: CGPoint(x: origin.x, y: origin.y))
        if !layout.geometry.overflowingEquations.isEmpty { drawWarning(on: shape, in: context) }
    }

    private func stroke(_ path: CGPath, _ stroke: Stroke, in context: CGContext) {
        guard let color = stroke.color, stroke.width > 0 else { return }
        context.addPath(path)
        context.setStrokeColor(.make(color))
        context.setLineWidth(stroke.width)
        context.setLineJoin(.round)
        switch stroke.dash {
        case .solid:
            context.setLineDash(phase: 0, lengths: [])
        case .dashed:
            context.setLineDash(phase: 0, lengths: [4 * stroke.width, 3 * stroke.width])
        case .dotted:
            context.setLineCap(.round)
            context.setLineDash(phase: 0, lengths: [0, 2.5 * stroke.width])
        }
        context.strokePath()
        context.setLineCap(.butt)
        context.setLineDash(phase: 0, lengths: [])
    }

    /// Flags a label whose equation is wider than the shape: an orange triangle at the top right corner.
    private func drawWarning(on shape: DrawingShape, in context: CGContext) {
        let corner = CGPoint(x: shape.x + shape.width - 4, y: shape.y + 4)
        context.setFillColor(Self.warning)
        context.addLines(between: [CGPoint(x: corner.x - 14, y: corner.y + 12), CGPoint(x: corner.x - 7, y: corner.y), CGPoint(x: corner.x, y: corner.y + 12)])
        context.fillPath()
        context.setFillColor(Self.paper)
        context.fill(CGRect(x: corner.x - 7.75, y: corner.y + 4, width: 1.5, height: 4))
        context.fill(CGRect(x: corner.x - 7.75, y: corner.y + 9, width: 1.5, height: 1.5))
    }

    // MARK: Connectors

    private func draw(_ connector: Connector, along points: [CGPoint], in context: CGContext) {
        guard points.count >= 2 else { return }
        if let color = connector.stroke.color, connector.stroke.width > 0 {
            var line = points
            let size = 6 + 3 * connector.stroke.width
            var heads: [[CGPoint]] = []
            if connector.endArrow == .arrow { heads.append(Self.arrowhead(at: &line, size: size)) }
            if connector.startArrow == .arrow {
                line.reverse()
                heads.append(Self.arrowhead(at: &line, size: size))
            }
            let path = CGMutablePath()
            path.addLines(between: line)
            stroke(path, connector.stroke, in: context)
            context.setFillColor(.make(color))
            for head in heads {
                context.addLines(between: head)
                context.fillPath()
            }
        }
        drawLabel(of: connector, along: points, in: context)
    }

    /// The triangle at the end of a line. The line is shortened to end inside it, so the tip stays sharp.
    private static func arrowhead(at line: inout [CGPoint], size: CGFloat) -> [CGPoint] {
        let tip = line[line.count - 1]
        let from = line[line.count - 2]
        let length = hypot(tip.x - from.x, tip.y - from.y)
        guard length > 0 else { return [] }
        let along = CGPoint(x: (tip.x - from.x) / length, y: (tip.y - from.y) / length)
        let back = min(size, length)
        let base = CGPoint(x: tip.x - along.x * back, y: tip.y - along.y * back)
        line[line.count - 1] = CGPoint(x: tip.x - along.x * back * 0.9, y: tip.y - along.y * back * 0.9)
        let half = size * 0.4
        return [tip, CGPoint(x: base.x - along.y * half, y: base.y + along.x * half), CGPoint(x: base.x + along.y * half, y: base.y - along.x * half)]
    }

    private func drawLabel(of connector: Connector, along points: [CGPoint], in context: CGContext) {
        guard !connector.label.text.isEmpty, let layout = layout(for: connector.label, width: Self.connectorLabelWidth) else { return }
        let middle = Self.middle(of: points)
        let origin = CGPoint(x: middle.x - Self.connectorLabelWidth / 2, y: middle.y - layout.geometry.height / 2)
        let lines = layout.geometry.lines
        if let left = lines.map(\.x).min(), let right = lines.map({ $0.x + $0.width }).max() {
            context.setFillColor(Self.paper)
            context.fill(CGRect(x: origin.x + left - 3, y: origin.y, width: right - left + 6, height: layout.geometry.height))
        }
        layout.draw(in: context, at: origin)
    }

    private static func middle(of points: [CGPoint]) -> CGPoint {
        let lengths = zip(points, points.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        var left = lengths.reduce(0, +) / 2
        for (index, length) in lengths.enumerated() {
            if left <= length, length > 0 {
                let part = left / length
                return CGPoint(
                    x: points[index].x + (points[index + 1].x - points[index].x) * part,
                    y: points[index].y + (points[index + 1].y - points[index].y) * part,
                )
            }
            left -= length
        }
        return points[0]
    }

    // MARK: Layout

    private func layout(for label: ObjectLabel, width: CGFloat) -> LabelLayout? {
        let key = LayoutKey(text: label.text, style: label.style, width: width)
        usedLayouts.insert(key)
        if let known = layouts[key] { return known }
        let layout = try? LabelLayout(source: key.text, style: key.style, width: key.width)
        layouts[key] = layout
        return layout
    }
}

extension CGColor {
    static func make(_ color: RGBA) -> CGColor { CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha) }
}
