public enum CanvasTool: Hashable, Sendable {
    case select
    case shape(ShapeKind)
    /// A rectangle with round corners.
    case roundedRectangle
    case line
    case arrow
    /// Draws a line along the pointer.
    case freeform
    /// A shape with straight sides, one click for each corner.
    case polygon
    /// Moves the corners of a shape, and the bends of a connector.
    case nodes
}

/// Everything about the canvas that decides what a click or drag does.
public struct CanvasState: Sendable {
    public var drawing: Drawing
    public var pageID: String
    public var selection: Set<String>
    public var tool: CanvasTool
    public var snap: SnapSettings
    /// The size of one point of the screen on the page.
    public var unit: Double
    /// How far beside a line or handle still counts, in points of the screen. Fingers need more than a mouse.
    public var reach: Double
    /// The corners of the polygon that is being drawn.
    public var corners: [DrawingPoint] = []
    /// Whether a new shape that starts on a corner of another one becomes part of it.
    public var merges = false
    /// The layer that new objects go to. Nil for the lowest.
    public var layer: String?
    /// What new objects look like.
    public var look = DrawingLook.standard

    public init(drawing: Drawing, pageID: String, selection: Set<String>, tool: CanvasTool, snap: SnapSettings, unit: Double, reach: Double) {
        self.drawing = drawing
        self.pageID = pageID
        self.selection = selection
        self.tool = tool
        self.snap = snap
        self.unit = unit
        self.reach = reach
    }

    var page: Page { drawing.page(pageID) }

    /// Nothing can be drawn on a hidden or locked layer.
    var canDraw: Bool { (page.allLayers.first { $0.id == layer } ?? page.allLayers[0]).isEditable }

    /// Adds a new object to the front of its layer, with the looks that new objects get.
    func inserting(_ object: DrawingObject) -> EditCommand {
        var object = object
        object.layer = layer
        look.apply(to: &object)
        return .insert(object, page: pageID, index: .max)
    }
}

public extension Drawing {
    /// Always finds one: a drawing has at least one page, and the first stands in for a page that is gone.
    func page(_ id: String) -> Page { pages.first { $0.id == id } ?? pages[0] }

    /// The drawing as it would look after some commands, or as it is if they do not fit.
    func applying(_ commands: [EditCommand]) -> Drawing {
        var new = self
        do { for command in commands { _ = try new.apply(command) } } catch { return self }
        return new
    }
}
