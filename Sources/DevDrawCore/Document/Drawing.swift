/// A whole drawing, as it is stored in a `.devdraw` file.
///
/// Every level keeps the fields it does not know in `extra`, so that saving never drops something a newer version or another tool has written.
/// Drawings are made by `DrawingReader` and changed only by `EditCommand`.
public struct Drawing: Equatable, Sendable {
    public internal(set) var pages: [Page]
    /// The linked data files, with the values that `%alias.name%` in a label stands for.
    public internal(set) var data: [DataLink] = []
    var extra: [JSONMember] = []
}

public struct Page: Equatable, Sendable {
    public let id: String
    public internal(set) var name: String?
    /// Nil for an infinite canvas.
    public internal(set) var paper: Paper?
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
        get {
            switch self {
            case let .shape(shape): shape.label
            case let .connector(connector): connector.label
            }
        }
        set { change({ $0.label = newValue }, { $0.label = newValue }) }
    }

    public var stroke: Stroke {
        get {
            switch self {
            case let .shape(shape): shape.stroke
            case let .connector(connector): connector.stroke
            }
        }
        set { change({ $0.stroke = newValue }, { $0.stroke = newValue }) }
    }

    /// Objects of a page with the same group name are selected together.
    public var group: String? {
        get {
            switch self {
            case let .shape(shape): shape.group
            case let .connector(connector): connector.group
            }
        }
        set { change({ $0.group = newValue }, { $0.group = newValue }) }
    }

    private mutating func change(_ changeShape: (inout DrawingShape) -> Void, _ changeConnector: (inout Connector) -> Void) {
        switch self {
        case var .shape(shape):
            changeShape(&shape)
            self = .shape(shape)
        case var .connector(connector):
            changeConnector(&connector)
            self = .connector(connector)
        }
    }
}

/// The Markdown text of an object and how it is drawn.
public struct ObjectLabel: Equatable, Sendable {
    /// Lines are separated by `\n`.
    public var text = ""
    public var style: LabelStyle
}

public enum ShapeKind: String, CaseIterable, Sendable { case rectangle, ellipse, diamond, triangle, parallelogram, cylinder, path, text }
public enum Dash: String, CaseIterable, Sendable { case solid, dashed, dotted }
public enum Arrowhead: String, CaseIterable, Sendable { case none, arrow }

/// How a connector gets from one point to the next.
public enum Routing: String, CaseIterable, Sendable {
    case straight
    /// Only horizontal and vertical lines.
    case elbow
    case curved
}

public struct Stroke: Equatable, Sendable {
    /// Nil draws no line.
    public var color: RGBA?
    public var width: Double
    public var dash = Dash.solid

    public init(color: RGBA?, width: Double, dash: Dash = .solid) {
        self.color = color
        self.width = width
        self.dash = dash
    }
}

public struct DrawingShape: Equatable, Sendable, Identifiable {
    public let id: String
    public let kind: ShapeKind
    /// The frame before rotation, in points. `y` points down.
    public var x, y, width, height: Double
    /// Clockwise, in degrees, about the centre.
    public var rotation = 0.0
    /// The corners of a `path`, as fractions of the frame. Other kinds have none.
    public var points: [DrawingPoint] = []
    /// Whether the last corner of a `path` is joined to the first.
    public var isClosed = false
    /// Whether a `path` is a curve through its points.
    public var isSmooth = false
    /// Nil leaves the shape transparent.
    public var fill: RGBA?
    public var stroke: Stroke
    /// Corner radius. Only rectangles use it.
    public var radius = 0.0
    public var label: ObjectLabel
    public var verticalAlignment: VerticalAlignment
    /// Space between the frame and the text.
    public var padding: Double
    public var group: String?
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
        fill = isText || kind == .path ? nil : DrawingDefaults.fill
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
    public var routing = Routing.straight
    public var stroke = Stroke(color: DrawingDefaults.stroke, width: DrawingDefaults.strokeWidth)
    public var startArrow = Arrowhead.none
    public var endArrow = Arrowhead.arrow
    public var label = ObjectLabel(style: LabelStyle(alignment: .center))
    public var group: String?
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
    /// The colour of `[missing: alias.name]`.
    static let missing = "#C71C1C"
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
    /// Points of one path or connector.
    static let maxPoints = 5000
}

public extension Drawing {
    /// What a new file starts with.
    static let blank = Drawing(pages: [Page(id: "page-1", objects: [])])

    /// The fonts of all labels that have text.
    var fonts: Set<LabelFont> { Set(pages.flatMap(\.objects).map(\.label).filter { !$0.text.isEmpty }.map(\.style.font)) }

    func page(holding id: String) -> Page? { pages.first { $0.objects.contains { $0.id == id } } }
    func object(_ id: String) -> DrawingObject? { pages.lazy.flatMap(\.objects).first { $0.id == id } }

    func shape(_ id: String) -> DrawingShape? {
        if case let .shape(shape) = object(id) { shape } else { nil }
    }
}
