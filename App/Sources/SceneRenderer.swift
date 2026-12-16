import CoreGraphics
import DevDrawCore
import DevDrawRender

/// Draws the proof page into a context whose y axis points down. Both platforms use it.
@MainActor
final class SceneRenderer {
    private struct LayoutKey: Hashable {
        let text: String
        let style: LabelStyle
        let width: CGFloat
    }

    private static let stroke = CGColor(srgbRed: 0.35, green: 0.4, blue: 0.47, alpha: 1)
    private static let warning = CGColor(srgbRed: 0.9, green: 0.49, blue: 0.05, alpha: 1)

    private var layouts: [LayoutKey: LabelLayout] = [:]

    /// - Parameters:
    ///   - editingID: the shape whose label the text view is showing. It is drawn upright and without its label.
    ///   - editingOverflows: whether that label holds an equation wider than the shape.
    func draw(_ scene: ProofScene, in context: CGContext, editingOverflows: Bool) {
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: ProofScene.pageSize))
        for shape in scene.shapes {
            draw(shape, isEditing: shape.id == scene.editingID, editingOverflows: editingOverflows, in: context)
        }
        let used = Set(scene.shapes.map(key))
        layouts = layouts.filter { used.contains($0.key) }
    }

    private func draw(_ shape: ProofShape, isEditing: Bool, editingOverflows: Bool, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        if !isEditing, shape.degrees != 0 {
            context.translateBy(x: shape.frame.midX, y: shape.frame.midY)
            context.rotate(by: shape.degrees * .pi / 180)
            context.translateBy(x: -shape.frame.midX, y: -shape.frame.midY)
        }
        drawOutline(of: shape, in: context)
        if isEditing {
            if editingOverflows { drawWarning(on: shape, in: context) }
            return
        }
        guard let layout = layout(for: shape) else { return }
        layout.draw(in: context, at: shape.textOrigin(height: layout.geometry.height))
        if !layout.geometry.overflowingEquations.isEmpty { drawWarning(on: shape, in: context) }
    }

    private func drawOutline(of shape: ProofShape, in context: CGContext) {
        let path = switch shape.outline {
        case .rectangle: CGPath(roundedRect: shape.frame, cornerWidth: 8, cornerHeight: 8, transform: nil)
        case .ellipse: CGPath(ellipseIn: shape.frame, transform: nil)
        case .none: CGPath(rect: .null, transform: nil)
        }
        if let fill = shape.fill {
            context.addPath(path)
            context.setFillColor(CGColor(srgbRed: fill.red, green: fill.green, blue: fill.blue, alpha: fill.alpha))
            context.fillPath()
        }
        context.addPath(path)
        context.setStrokeColor(Self.stroke)
        context.setLineWidth(1.5)
        context.strokePath()
    }

    /// Flags a label whose equation is wider than the shape: an orange triangle at the top right corner.
    private func drawWarning(on shape: ProofShape, in context: CGContext) {
        let corner = CGPoint(x: shape.frame.maxX - 4, y: shape.frame.minY + 4)
        context.setFillColor(Self.warning)
        context.addLines(between: [CGPoint(x: corner.x - 14, y: corner.y + 12), CGPoint(x: corner.x - 7, y: corner.y), CGPoint(x: corner.x, y: corner.y + 12)])
        context.fillPath()
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: corner.x - 7.75, y: corner.y + 4, width: 1.5, height: 4))
        context.fill(CGRect(x: corner.x - 7.75, y: corner.y + 9, width: 1.5, height: 1.5))
    }

    private func key(for shape: ProofShape) -> LayoutKey { LayoutKey(text: shape.text, style: shape.style, width: shape.textWidth) }

    private func layout(for shape: ProofShape) -> LabelLayout? {
        let key = key(for: shape)
        if let known = layouts[key] { return known }
        let layout = try? LabelLayout(source: key.text, style: key.style, width: key.width)
        layouts[key] = layout
        return layout
    }
}
