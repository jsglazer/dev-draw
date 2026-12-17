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
            drawPlaces(on: shape, active: step?.anchor, in: context)
        }
        let selection = step?.selection ?? model.selection
        if selection.count > 1 {
            for case let .shape(shape) in page.objects where selection.contains(shape.id) { outline(shape.frame, in: context) }
        }
        if step?.marquee == nil { drawHandles(SelectionHandles(page, selection: selection, unit: unit, editsNodes: model.tool == .nodes), in: context) }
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

    /// Where a connector's end can go on a shape: its marked places, and its middle, which holds on to the whole shape. The place the end or corner
    /// would go to is filled.
    private func drawPlaces(on shape: DrawingShape, active: DrawingPoint?, in context: CGContext) {
        let isConnector = model.tool == .line || model.tool == .arrow || model.tool == .select
        let center = DrawingPoint(x: shape.x + shape.width / 2, y: shape.y + shape.height / 2)
        let places = isConnector ? shape.anchorPositions + [center] : []
        for place in places + (active.map { [$0] } ?? []) {
            let isActive = place == active
            let size = handleSize * unit * (isActive ? 1.2 : place == center ? 1 : 0.7)
            let dot = CGRect(x: place.x - size / 2, y: place.y - size / 2, width: size, height: size)
            context.setFillColor(isActive ? accent : Self.white)
            context.fillEllipse(in: dot)
            context.strokeEllipse(in: dot)
            // The middle is a ring with a dot, so it reads as a target.
            if place == center, !isActive {
                context.setFillColor(accent)
                context.fillEllipse(in: dot.insetBy(dx: size * 0.3, dy: size * 0.3))
            }
        }
    }

    private func outline(_ frame: RotatedRect, in context: CGContext) {
        context.addLines(between: frame.corners.map(\.cgPoint))
        context.closePath()
        context.strokePath()
    }

    /// Square for corners of a frame or shape, round for the rest. Handles that make a new point are filled.
    private static func look(of kind: SelectionHandles.Kind) -> (isRound: Bool, isSolid: Bool) {
        switch kind {
        case .resize, .node: (false, false)
        case .newBend, .newNode: (true, true)
        default: (true, false)
        }
    }

    private func drawHandles(_ handles: SelectionHandles, in context: CGContext) {
        if let frame = handles.frame { outline(frame, in: context) }
        if let line = handles.nodeLine {
            context.addLines(between: line.points.map(\.cgPoint))
            if line.isClosed { context.closePath() }
            context.strokePath()
        }
        // While a label is edited only the frame stays.
        guard model.editingID == nil else { return }
        let size = handleSize * unit
        for handle in handles.handles {
            let (isRound, isSolid) = Self.look(of: handle.kind)
            var box = CGRect(x: handle.position.x - size / 2, y: handle.position.y - size / 2, width: size, height: size)
            // Handles that make a new point are smaller and see-through.
            if isSolid { box = box.insetBy(dx: size * 0.15, dy: size * 0.15) }
            context.setFillColor(isSolid ? accent.copy(alpha: 0.5) ?? accent : Self.white)
            if isRound { context.fillEllipse(in: box) } else { context.fill(box) }
            if isSolid { continue }
            if isRound { context.strokeEllipse(in: box) } else { context.stroke(box) }
        }
    }
}
