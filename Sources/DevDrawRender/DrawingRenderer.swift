import CoreGraphics
import DevDrawCore

/// Draws a page. The screen, all exports and the command-line tool use this one.
@MainActor
public final class DrawingRenderer {
    /// The label a text view is showing at the moment. The renderer leaves it out and draws its shape upright.
    public struct EditedLabel {
        let objectID: String
        let geometry: LabelGeometry

        public init(objectID: String, geometry: LabelGeometry) {
            self.objectID = objectID
            self.geometry = geometry
        }
    }

    private struct LayoutKey: Hashable {
        let text: String
        let style: LabelStyle
        let width: CGFloat
        var fonts = DrawingFonts.generation
    }

    private static let paper = RGBA(red: 1, green: 1, blue: 1)
    private static let warning = RGBA(red: 0.9, green: 0.49, blue: 0.05)
    private static let gridColor = RGBA(red: 0.1, green: 0.25, blue: 0.5, alpha: 0.1)
    /// The width at which the label of a connector wraps.
    public nonisolated static let connectorLabelWidth: CGFloat = 160

    private var layouts: [LayoutKey: LabelLayout] = [:]
    private var usedLayouts: Set<LayoutKey> = []

    /// What the variables in labels stand for. Set this before drawing a page.
    public var variables: LabelVariables { didSet { if variables != oldValue { layouts = [:] } } }
    /// Whether the value of a variable, given as `alias.name`, may be out of date. Labels that use one get a mark on screen.
    public var isOutdated: (String) -> Bool = { _ in false }

    public init(variables: LabelVariables = .none) { self.variables = variables }

    /// Draws the page for editing: white paper, warning marks and, if wanted, a grid. The y axis of the context points down.
    ///
    /// An infinite canvas is white wherever the context shows it.
    public func draw(_ page: Page, grid: Grid? = nil, editing: EditedLabel? = nil, in context: CGContext) {
        let surface = ContextSurface(context: context)
        let sheet = page.sheet ?? context.boundingBoxOfClipPath
        surface.fill(CGPath(rect: sheet, transform: nil), Self.paper)
        if let grid { drawGrid(grid, on: sheet, in: context) }
        usedLayouts = []
        draw(page.visible, of: page, editing: editing, showsWarnings: true, on: surface)
        layouts = layouts.filter { usedLayouts.contains($0.key) }
    }

    /// Draws some objects of a page, given from back to front, and nothing that does not belong to the drawing.
    func draw(_ objects: [DrawingObject], of page: Page, on surface: any DrawingSurface) {
        draw(objects, of: page, editing: nil, showsWarnings: false, on: surface)
    }

    private func draw(_ objects: [DrawingObject], of page: Page, editing: EditedLabel?, showsWarnings: Bool, on surface: any DrawingSurface) {
        // Lines that can be jumped over: the connectors behind each one that have a line to show.
        var behind: [Curve] = []
        for object in objects {
            let editing = editing?.objectID == object.id ? editing : nil
            surface.separately {
                switch object {
                case let .shape(shape): draw(shape, editing: editing, showsWarnings: showsWarnings, on: surface)
                case let .connector(connector):
                    guard let route = page.route(of: connector) else { return }
                    let jumps = connector.jumps == .none ? [] : Self.crossings(of: connector, along: route, over: behind)
                    draw(connector, along: (route, jumps), editing: editing, showsWarnings: showsWarnings, on: surface)
                    if connector.stroke.color != nil, connector.stroke.width > 0 { behind.append(route) }
                }
            }
        }
    }

    private static func crossings(of connector: Connector, along route: Curve, over others: [Curve]) -> [DrawingPoint] {
        route.crossings(over: others, margin: Curve.jumpRadius(strokeWidth: connector.stroke.width))
    }

    private func drawGrid(_ grid: Grid, on sheet: CGRect, in context: CGContext) {
        let zoom = abs(context.userSpaceToDeviceSpaceTransform.a)
        // Every few lines one is drawn twice, which makes it stronger. When zoomed out, only those are left, and then none.
        for step in [grid.step, Double(grid.strong) * grid.step] where step * zoom >= 8 {
            let visible = sheet.intersection(context.boundingBoxOfClipPath)
            guard !visible.isEmpty else { return }
            for x in stride(from: (visible.minX / step).rounded(.up) * step, through: visible.maxX, by: step) {
                context.addLines(between: [CGPoint(x: x, y: visible.minY), CGPoint(x: x, y: visible.maxY)])
            }
            for y in stride(from: (visible.minY / step).rounded(.up) * step, through: visible.maxY, by: step) {
                context.addLines(between: [CGPoint(x: visible.minX, y: y), CGPoint(x: visible.maxX, y: y)])
            }
            context.setStrokeColor(.make(Self.gridColor))
            context.setLineWidth(1 / zoom)
            context.strokePath()
        }
    }

    // MARK: Shapes

    private func draw(_ shape: DrawingShape, editing: EditedLabel?, showsWarnings: Bool, on surface: any DrawingSurface) {
        if editing == nil, shape.rotation != 0 {
            surface.turn(by: shape.rotation, about: CGPoint(x: shape.x + shape.width / 2, y: shape.y + shape.height / 2))
        }
        let outline = shape.outline
        if let fill = shape.fill { surface.fill(outline, fill) }
        if let image = shape.image { surface.draw(image, in: CGRect(x: shape.x, y: shape.y, width: shape.width, height: shape.height)) }
        if let color = shape.stroke.color, shape.stroke.width > 0 { surface.stroke(outline, color, shape.stroke) }
        var geometry = editing?.geometry
        var isOutdated = false
        for (layout, origin) in fieldLayouts(of: shape) {
            surface.draw(layout, at: origin)
            isOutdated = isOutdated || self.isOutdated(layout)
        }
        if editing == nil, let layout = layout(for: shape.label, width: shape.textWidth) {
            let origin = shape.textOrigin(height: layout.geometry.height)
            surface.draw(layout, at: CGPoint(x: origin.x, y: origin.y))
            geometry = layout.geometry
            isOutdated = isOutdated || self.isOutdated(layout)
        }
        guard showsWarnings else { return }
        let hasWideEquation = geometry?.overflowingEquations.isEmpty == false
        if hasWideEquation { drawWarning(on: shape, on: surface) }
        if isOutdated { drawOutdatedMark(at: CGPoint(x: shape.x + shape.width - (hasWideEquation ? 28 : 11), y: shape.y + 10), on: surface) }
    }

    /// Flags a label whose equation is wider than the shape: an orange triangle at the top right corner.
    private func drawWarning(on shape: DrawingShape, on surface: any DrawingSurface) {
        let corner = CGPoint(x: shape.x + shape.width - 4, y: shape.y + 4)
        let triangle = CGMutablePath()
        triangle.addLines(between: [
            CGPoint(x: corner.x - 14, y: corner.y + 12), CGPoint(x: corner.x - 7, y: corner.y), CGPoint(x: corner.x, y: corner.y + 12),
        ])
        surface.fill(triangle, Self.warning)
        let mark = CGMutablePath()
        mark.addRect(CGRect(x: corner.x - 7.75, y: corner.y + 4, width: 1.5, height: 4))
        mark.addRect(CGRect(x: corner.x - 7.75, y: corner.y + 9, width: 1.5, height: 1.5))
        surface.fill(mark, Self.paper)
    }

    private func isOutdated(_ layout: LabelLayout) -> Bool { layout.composed.label.variableKeys.contains(where: isOutdated) }

    /// Flags a label with a value that could not be reloaded: an orange clock.
    private func drawOutdatedMark(at center: CGPoint, on surface: any DrawingSurface) {
        surface.fill(CGPath(ellipseIn: CGRect(x: center.x - 6.5, y: center.y - 6.5, width: 13, height: 13), transform: nil), Self.warning)
        let hands = CGMutablePath()
        hands.addLines(between: [CGPoint(x: center.x, y: center.y - 4), center, CGPoint(x: center.x + 3, y: center.y + 1.5)])
        surface.stroke(hands, Self.paper, Stroke(color: Self.paper, width: 1.5))
    }

    // MARK: Connectors

    /// - Parameter line: the route, and the crossings that the connector jumps over.
    private func draw(
        _ connector: Connector, along line: (route: Curve, jumps: [DrawingPoint]), editing: EditedLabel?, showsWarnings: Bool, on surface: any DrawingSurface,
    ) {
        let (route, jumps) = line
        let layout = editing == nil ? layout(for: connector.label, width: Self.connectorLabelWidth) : nil
        if let color = connector.stroke.color, connector.stroke.width > 0 {
            let (line, heads) = Self.line(of: connector, along: route)
            surface.separately {
                // The line is interrupted under its label, so whatever lies behind shows through.
                if let box = (editing?.geometry ?? layout?.geometry).flatMap({ Self.labelBox($0, on: route) }) {
                    surface.leaveOut(box, of: line.bounds.union(box).insetBy(dx: -1 - connector.stroke.width, dy: -1 - connector.stroke.width))
                }
                let radius = Curve.jumpRadius(strokeWidth: connector.stroke.width)
                surface.stroke(line.path(jumping: jumps, radius: radius, style: connector.jumps), color, connector.stroke)
            }
            for head in heads { surface.fill(head, color) }
        }
        guard let layout else { return }
        surface.draw(layout, at: Self.labelOrigin(height: layout.geometry.height, on: route))
        if showsWarnings, isOutdated(layout), let box = Self.labelBox(layout.geometry, on: route) {
            drawOutdatedMark(at: CGPoint(x: box.maxX + 7, y: box.minY), on: surface)
        }
    }

    /// The line without the room its arrowheads take, and the arrowheads.
    private static func line(of connector: Connector, along route: Curve) -> (line: Curve, heads: [CGPath]) {
        var line = route
        var heads: [CGPath] = []
        func addHead() {
            let size = 6 + 3 * connector.stroke.width
            guard let along = line.endDirection else { return }
            // A very short line gets a smaller arrowhead, so that it does not stick out at the other end.
            let length = min(size, route.start == route.end ? size : max(1, route.start.distance(to: route.end)))
            let tip = line.end, base = tip - along * length, across = DrawingPoint(x: -along.y, y: along.x) * (size * 0.4)
            let head = CGMutablePath()
            head.addLines(between: [tip.cgPoint, (base + across).cgPoint, (base - across).cgPoint])
            head.closeSubpath()
            heads.append(head)
            // The line ends inside the arrowhead, so the tip stays sharp.
            line = line.shortened(by: length * 0.9)
        }
        if connector.endArrow == .arrow { addHead() }
        if connector.startArrow == .arrow {
            line = line.reversed
            addHead()
        }
        return (line, heads)
    }

    /// Where the label of a connector starts: its column is centred on the middle of the line.
    public nonisolated static func labelOrigin(height: Double, on route: Curve) -> CGPoint {
        CGPoint(x: route.middle.x - connectorLabelWidth / 2, y: route.middle.y - height / 2)
    }

    /// The space the text of a connector really takes.
    private static func labelBox(_ geometry: LabelGeometry, on route: Curve) -> CGRect? {
        let origin = labelOrigin(height: geometry.height, on: route)
        return geometry.inkBox.map { $0.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -3, dy: 0) }
    }

    /// The size of a connector's label, or nil if it has none.
    public func labelSize(of connector: Connector) -> CGSize? {
        layout(for: connector.label, width: Self.connectorLabelWidth)?.geometry.inkBox?.size
    }

    /// The height of a shape's text, or nil if it has none.
    public func textHeight(of shape: DrawingShape) -> Double? { layout(for: shape.label, width: shape.textWidth)?.geometry.height }

    /// The room that a text takes on a single line, or nil if there is none.
    public func lineSize(of label: ObjectLabel) -> SVGDrawing.TextSize? {
        guard let geometry = layout(for: label, width: Self.fieldWidth)?.geometry, let ink = geometry.inkBox,
              let line = geometry.lines.first else { return nil }
        return SVGDrawing.TextSize(width: ink.width, height: geometry.height, baseline: line.baseline)
    }

    // MARK: Bounds

    /// The space that objects of a page take, with their lines, arrowheads and text, even where text sticks out of its shape. Nil if there are none.
    func bounds(of objects: [DrawingObject], on page: Page) -> CGRect? {
        var box = CGRect.null
        for object in objects {
            switch object {
            case let .shape(shape):
                let reach = shape.stroke.color == nil ? 0 : shape.stroke.width / 2
                var content = shape.outline.boundingBoxOfPath.insetBy(dx: -reach, dy: -reach)
                if let geometry = layout(for: shape.label, width: shape.textWidth)?.geometry, let ink = geometry.inkBox {
                    let origin = shape.textOrigin(height: geometry.height)
                    content = content.union(ink.offsetBy(dx: origin.x, dy: origin.y))
                }
                for (layout, origin) in fieldLayouts(of: shape) {
                    if let ink = layout.geometry.inkBox { content = content.union(ink.offsetBy(dx: origin.x, dy: origin.y)) }
                }
                let center = DrawingPoint(x: shape.x + shape.width / 2, y: shape.y + shape.height / 2)
                for corner in [(content.minX, content.minY), (content.maxX, content.minY), (content.maxX, content.maxY), (content.minX, content.maxY)] {
                    let point = DrawingPoint(x: corner.0, y: corner.1).turned(by: shape.rotation, about: center)
                    box = box.union(CGRect(origin: point.cgPoint, size: .zero))
                }
            case let .connector(connector):
                guard let route = page.route(of: connector) else { continue }
                let (line, heads) = Self.line(of: connector, along: route)
                // A jump rises above the line.
                let reach = connector.stroke.width / 2 + (connector.jumps == .none ? 0 : Curve.jumpRadius(strokeWidth: connector.stroke.width))
                box = heads.reduce(box.union(line.bounds.insetBy(dx: -reach, dy: -reach))) { $0.union($1.boundingBoxOfPath) }
                if let geometry = layout(for: connector.label, width: Self.connectorLabelWidth)?.geometry, let label = Self.labelBox(geometry, on: route) {
                    box = box.union(label)
                }
            }
        }
        return box.isNull ? nil : box
    }

    // MARK: Layout

    /// Texts on a picture stay on one line, however long a value is.
    nonisolated static let fieldWidth: CGFloat = 10000

    /// The texts on a picture, and the top left corner of each before the shape is turned.
    private func fieldLayouts(of shape: DrawingShape) -> [(layout: LabelLayout, origin: CGPoint)] {
        shape.fields.compactMap { field in
            guard let layout = layout(for: shape.label(for: field), width: Self.fieldWidth), let ink = layout.geometry.inkBox,
                  let line = layout.geometry.lines.first else { return nil }
            let anchor = switch field.alignment {
            case .left: ink.minX
            case .center: ink.midX
            case .right: ink.maxX
            }
            return (layout, CGPoint(x: shape.x + field.place.x * shape.width - anchor, y: shape.y + field.place.y * shape.height - line.baseline))
        }
    }

    /// Nil if there is no text.
    private func layout(for label: ObjectLabel, width: CGFloat) -> LabelLayout? {
        guard !label.text.isEmpty else { return nil }
        let key = LayoutKey(text: label.text, style: label.style, width: width)
        usedLayouts.insert(key)
        if let known = layouts[key] { return known }
        let layout = try? LabelLayout(source: key.text, variables: variables, style: key.style, width: key.width)
        layouts[key] = layout
        return layout
    }
}

extension LabelGeometry {
    /// The part of the column that has text or equations on it.
    var inkBox: CGRect? {
        let boxes = lines.map { CGRect(x: $0.x, y: 0, width: $0.width, height: height) }
            + equations.map { CGRect(x: $0.x, y: $0.top, width: $0.width, height: $0.height) }
        return boxes.isEmpty ? nil : boxes.reduce(.null) { $0.union($1) }
    }
}
