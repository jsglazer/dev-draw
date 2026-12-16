import CoreGraphics
import DevDrawCore

/// What the canvas shows on top of the page: the selection, its handles, guides and the rectangle that selects. None of it is ever exported.
@MainActor
struct CanvasOverlay {
    let model: DocumentModel
    let accent: CGColor
    /// The size of one point of the screen on the page.
    let unit: CGFloat
    /// The size of a handle on the screen.
    let handleSize: CGFloat

    private static let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    private static let guideColor = CGColor(srgbRed: 0.93, green: 0.16, blue: 0.55, alpha: 1)

    func draw(in context: CGContext) {
        let page = model.shownPage, step = model.preview
        context.setLineWidth(unit)
        context.setLineDash(phase: 0, lengths: [])
        context.setStrokeColor(accent)
        if let target = step?.target, let shape = page.objects.compactMap({ if case let .shape(shape) = $0, shape.id == target { shape } else { nil } }).first {
            context.setLineWidth(3 * unit)
            outline(shape.frame, in: context)
            context.setLineWidth(unit)
        }
        let selection = step?.selection ?? model.selection
        if selection.count > 1 {
            for case let .shape(shape) in page.objects where selection.contains(shape.id) { outline(shape.frame, in: context) }
        }
        if step?.marquee == nil { drawHandles(SelectionHandles(page, selection: selection, unit: unit), in: context) }
        if let marquee = step?.marquee {
            context.setFillColor(accent.copy(alpha: 0.12) ?? accent)
            context.fill(marquee)
            context.stroke(marquee)
        }
        drawCorners(in: context)
        context.setStrokeColor(Self.guideColor)
        for guide in step?.guides ?? [] { context.strokeLineSegments(between: [guide.from.cgPoint, guide.to.cgPoint]) }
    }

    /// The polygon so far. Its first corner is a ring, because a click on it closes the shape.
    private func drawCorners(in context: CGContext) {
        let corners = model.preview.map(\.corners).flatMap { $0.isEmpty ? nil : $0 } ?? model.corners
        guard model.tool == .polygon, let first = corners.first else { return }
        context.addLines(between: corners.map(\.cgPoint))
        context.setLineWidth(1.5 * unit)
        context.strokePath()
        context.setLineWidth(unit)
        for (index, corner) in corners.enumerated() {
            let size = handleSize * unit * (index == 0 ? 1.5 : 0.8)
            let dot = CGRect(x: corner.x - size / 2, y: corner.y - size / 2, width: size, height: size)
            context.setFillColor(corner == first ? Self.white : accent)
            context.fillEllipse(in: dot)
            context.strokeEllipse(in: dot)
        }
    }

    private func outline(_ frame: RotatedRect, in context: CGContext) {
        context.addLines(between: frame.corners.map(\.cgPoint))
        context.closePath()
        context.strokePath()
    }

    private func drawHandles(_ handles: SelectionHandles, in context: CGContext) {
        if let frame = handles.frame { outline(frame, in: context) }
        // While a label is edited only the frame stays.
        guard model.editingID == nil else { return }
        let size = handleSize * unit
        for handle in handles.handles {
            var box = CGRect(x: handle.position.x - size / 2, y: handle.position.y - size / 2, width: size, height: size)
            var isRound = true, isSolid = false
            switch handle.kind {
            case .resize: isRound = false
            case .newBend:
                box = box.insetBy(dx: size * 0.15, dy: size * 0.15)
                isSolid = true
            default: break
            }
            context.setFillColor(isSolid ? accent.copy(alpha: 0.5) ?? accent : Self.white)
            if isRound { context.fillEllipse(in: box) } else { context.fill(box) }
            if isSolid { continue }
            if isRound { context.strokeEllipse(in: box) } else { context.stroke(box) }
        }
    }
}
