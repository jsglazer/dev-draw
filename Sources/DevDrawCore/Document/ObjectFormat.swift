/// The looks of an object, to give them to others.
public struct ObjectFormat: Equatable, Sendable {
    private let source: DrawingObject

    public init(_ object: DrawingObject) { source = object }

    /// Changes the looks of another object and nothing else. Between a shape and a connector, only the line and the text are alike.
    public func apply(to object: inout DrawingObject) {
        object.label.style = source.label.style
        switch (source, object) {
        case let (.shape(from), .shape(shape)):
            var shape = shape
            shape.fill = from.fill
            shape.stroke = from.stroke
            shape.radius = from.radius
            shape.verticalAlignment = from.verticalAlignment
            shape.padding = from.padding
            object = .shape(shape)
        case let (.connector(from), .connector(connector)):
            var connector = connector
            connector.stroke = from.stroke
            connector.routing = from.routing
            connector.startArrow = from.startArrow
            connector.endArrow = from.endArrow
            connector.jumps = from.jumps
            object = .connector(connector)
        default:
            // A connector without a line would be invisible.
            if source.stroke.color != nil { object.stroke = source.stroke }
        }
    }
}
