/// The looks that new objects get.
public struct DrawingLook: Equatable, Sendable {
    /// Nil leaves shapes transparent.
    public var fill: RGBA?
    /// The outline of shapes, and lines.
    public var stroke: Stroke
    public var textColor: RGBA

    public init(fill: RGBA?, stroke: Stroke, textColor: RGBA) {
        self.fill = fill
        self.stroke = stroke
        self.textColor = textColor
    }

    public static let standard = DrawingLook(
        fill: DrawingDefaults.fill, stroke: Stroke(color: DrawingDefaults.stroke, width: DrawingDefaults.strokeWidth), textColor: .black,
    )

    /// Changes only what an object of its kind has: a text box stays without a frame, and an open line without a fill.
    public func apply(to object: inout DrawingObject) {
        object.label.style.color = textColor
        switch object {
        case var .shape(shape):
            if shape.fill != nil { shape.fill = fill }
            if shape.stroke.color != nil {
                // An open path that has no line would be invisible.
                let color = stroke.color ?? (shape.kind == .path && !shape.isClosed ? shape.stroke.color : nil)
                shape.stroke = Stroke(color: color, width: stroke.width, dash: stroke.dash)
            }
            object = .shape(shape)
        case var .connector(connector):
            connector.stroke = Stroke(color: stroke.color ?? connector.stroke.color, width: stroke.width, dash: stroke.dash)
            object = .connector(connector)
        }
    }
}
