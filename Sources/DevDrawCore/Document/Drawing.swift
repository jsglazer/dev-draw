/// A whole drawing, as it is stored in a `.devdraw` file.
///
/// Every level keeps the fields it does not know in `extra`, so that saving never drops something a newer version or another tool has written.
/// Drawings are made by `DrawingReader` and changed only by `EditCommand`.
public struct Drawing: Equatable, Sendable {
    public internal(set) var pages: [Page]
    var extra: [JSONMember] = []
}

public struct Page: Equatable, Sendable {
    public let id: String
    public internal(set) var name: String?
    /// From back to front.
    public internal(set) var objects: [DrawingObject]
    var extra: [JSONMember] = []
}

public enum DrawingObject: Equatable, Sendable, Identifiable {
    case shape(DrawingShape)
    case connector(Connector)

    public var id: String {
        switch self {
        case let .shape(shape): shape.id
        case let .connector(connector): connector.id
        }
    }

    public var label: ObjectLabel {
        switch self {
        case let .shape(shape): shape.label
        case let .connector(connector): connector.label
        }
    }
}

/// The Markdown text of an object and how it is drawn.
public struct ObjectLabel: Equatable, Sendable {
    /// Lines are separated by `\n`.
    public var text = ""
    public var style: LabelStyle
}

public enum ShapeKind: String, CaseIterable, Sendable { case rectangle, ellipse, diamond, triangle, parallelogram, cylinder, text }
public enum Dash: String, CaseIterable, Sendable { case solid, dashed, dotted }
public enum Arrowhead: String, CaseIterable, Sendable { case none, arrow }

public struct Stroke: Equatable, Sendable {
    /// Nil draws no line.
    public var color: RGBA?
    public var width: Double
    public var dash = Dash.solid
}

public struct DrawingShape: Equatable, Sendable, Identifiable {
    public let id: String
    public let kind: ShapeKind
    /// The frame before rotation, in points. `y` points down.
    public var x, y, width, height: Double
    /// Clockwise, in degrees, about the centre.
    public var rotation = 0.0
    /// Nil leaves the shape transparent.
    public var fill: RGBA?
    public var stroke: Stroke
    /// Corner radius. Only rectangles use it.
    public var radius = 0.0
    public var label: ObjectLabel
    public var verticalAlignment: VerticalAlignment
    /// Space between the frame and the text.
    public var padding: Double
    var extra: [JSONMember] = []

    /// A shape with the default look of its kind.
    public init(id: String, kind: ShapeKind, x: Double, y: Double, width: Double, height: Double) {
        self.id = id
        self.kind = kind
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        let isText = kind == .text
        fill = isText ? nil : DrawingDefaults.fill
        stroke = Stroke(color: isText ? nil : DrawingDefaults.stroke, width: DrawingDefaults.strokeWidth)
        label = ObjectLabel(style: LabelStyle(alignment: isText ? .left : .center))
        verticalAlignment = isText ? .top : .middle
        padding = isText ? 0 : DrawingDefaults.padding
    }

    public var frame: RotatedRect { RotatedRect(x: x, y: y, width: width, height: height, degrees: rotation) }
    public var textWidth: Double { max(1, width - 2 * padding) }

    /// The top left corner of text of a given height, before rotation.
    public func textOrigin(height textHeight: Double) -> (x: Double, y: Double) {
        let top = switch verticalAlignment {
        case .top: y + padding
        case .middle: y + (height - textHeight) / 2
        case .bottom: y + height - padding - textHeight
        }
        return (x + padding, top)
    }
}

/// A line between two ends, each on a shape or at a fixed point.
public struct Connector: Equatable, Sendable, Identifiable {
    public let id: String
    public var from, to: ConnectorEnd
    /// Bend points between the two ends.
    public var points: [DrawingPoint] = []
    public var stroke = Stroke(color: DrawingDefaults.stroke, width: DrawingDefaults.strokeWidth)
    public var startArrow = Arrowhead.none
    public var endArrow = Arrowhead.arrow
    public var label = ObjectLabel(style: LabelStyle(alignment: .center))
    var extra: [JSONMember] = []

    public init(id: String, from: ConnectorEnd, to: ConnectorEnd) {
        self.id = id
        self.from = from
        self.to = to
    }

    /// The shapes this connector is attached to.
    var targets: [String] { [from, to].compactMap(\.shapeID) }
}

public struct ConnectorEnd: Equatable, Sendable {
    public enum Place: Equatable, Sendable {
        /// On the middle of whichever side faces the other end.
        case nearestSide(of: String)
        /// At a fixed place on a shape. Both fractions run from 0 at the top left to 1 at the bottom right of its frame.
        case fixed(on: String, at: DrawingPoint)
        /// Not attached to anything.
        case free(DrawingPoint)
    }

    public var place: Place
    var extra: [JSONMember] = []

    public init(_ place: Place) { self.place = place }

    public var shapeID: String? {
        switch place {
        case let .nearestSide(id), let .fixed(id, _): id
        case .free: nil
        }
    }
}

public struct DrawingPoint: Equatable, Sendable {
    public var x, y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// What a field means when the file leaves it out. `Docs/FORMAT.md` and the JSON Schema list the same values.
enum DrawingDefaults {
    static let fill = RGBA(hex: "#FFFFFF")
    static let stroke = RGBA(hex: "#596678")
    static let strokeWidth = 1.5
    static let padding = 10.0
}

/// The values a file may hold. Anything outside these could hang or crash the layout.
enum DrawingLimits {
    static let maxFileSize = 32 * 1024 * 1024
    static let coordinate = -100_000.0 ... 100_000.0
    static let size = 0.01 ... 100_000.0
    static let rotation = -360.0 ... 360.0
    static let strokeWidth = 0.0 ... 1000.0
    static let distance = 0.0 ... 10000.0
    static let fontSize = 1.0 ... 1000.0
    static let fraction = 0.0 ... 1.0
}

public extension Drawing {
    func page(holding id: String) -> Page? { pages.first { $0.objects.contains { $0.id == id } } }
    func object(_ id: String) -> DrawingObject? { pages.lazy.flatMap(\.objects).first { $0.id == id } }

    func shape(_ id: String) -> DrawingShape? {
        if case let .shape(shape) = object(id) { shape } else { nil }
    }
}
