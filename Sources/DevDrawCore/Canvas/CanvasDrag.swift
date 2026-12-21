import CoreGraphics
import Foundation

/// One press of the mouse button or finger on the canvas, from start to end.
///
/// It works on the page as it was at the start and changes nothing. Each movement gives the commands that lead from there to where the pointer is
/// now. The canvas shows their result, and carries them out once, as one undo step, when the button comes up.
public struct CanvasDrag: Sendable {
    public struct Modifiers: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        /// Adds to the selection, keeps proportions, and turns in steps of 15°.
        public static let constrain = Modifiers(rawValue: 1)
        /// Switches snapping off.
        public static let free = Modifiers(rawValue: 2)
    }

    public struct Step: Equatable, Sendable {
        public var commands: [EditCommand] = []
        public var selection: Set<String>
        public var guides: [Guide] = []
        /// The rectangle that selects what is inside it.
        public var marquee: CGRect?
        /// The shape that a connector's end would be attached to, or that a corner snapped to.
        public var target: String?
        /// The place on the target where the end or corner would go. For an end attached to the whole shape, its middle.
        public var anchor: DrawingPoint?
        /// The object that was drawn, so that its label can be opened.
        public var created: String?
        /// The corners of a polygon that is not finished.
        public var corners: [DrawingPoint] = []
    }

    private enum Action {
        case move(clicked: String)
        case resize(x: Double, y: Double, frame: RotatedRect)
        case rotate(frame: RotatedRect)
        case marquee
        case connectorEnd(Connector, isStart: Bool)
        case bend(Connector, index: Int)
        case node(NodeDrag)
        case draw(Connector?)
        case freeform
        case corner
        /// Drawing on a layer that is hidden or locked does nothing.
        case nothing
    }

    let state: CanvasState
    let page: Page
    let start: DrawingPoint
    private let action: Action
    let selection: Set<String>
    private let wasSelected: Bool
    private let extends: Bool
    let newID: String
    var trail: [DrawingPoint]
    /// A press that hardly moves is a click.
    public private(set) var hasMoved = false

    /// - Parameter labelSize: see `Page.object(at:tolerance:labelSize:)`.
    public init(_ state: CanvasState, at point: DrawingPoint, modifiers: Modifiers = [], labelSize: (Connector) -> CGSize? = { _ in nil }) {
        self.state = state
        page = state.page
        start = point
        trail = [point]
        extends = modifiers.contains(.constrain)
        var names = state.drawing.names
        var selection = state.selection
        var wasSelected = false
        switch state.tool {
        case _ where state.tool != .select && state.tool != .nodes && !state.canDraw:
            newID = ""
            action = .nothing
        case .select, .nodes:
            newID = ""
            let handles = SelectionHandles(page, selection: selection, unit: state.unit, editsNodes: state.tool == .nodes)
            if let handle = handles.handle(at: point, tolerance: state.reach * state.unit), let action = Self.action(
                for: handle.kind,
                handles,
                page,
                selection,
            ) {
                self.action = action
            } else if let hit = page.object(at: point, tolerance: state.reach * 0.6 * state.unit, labelSize: labelSize) {
                wasSelected = selection.contains(hit.id)
                if !wasSelected { selection = (extends ? selection : []).union(page.expanded([hit.id])) }
                action = .move(clicked: hit.id)
            } else {
                action = .marquee
                if !extends { selection = [] }
            }
        case .shape, .roundedRectangle:
            let kind: ShapeKind = if case let .shape(kind) = state.tool { kind } else { .rectangle }
            newID = names.take(kind.rawValue)
            action = .draw(nil)
        case .line, .arrow:
            newID = names.take(Connector.typeName)
            let origin = Self.attachment(at: point, in: page, state, snaps: !modifiers.contains(.free))
            var connector = Connector(id: newID, from: origin.end, to: origin.end)
            connector.endArrow = state.tool == .arrow ? .arrow : .none
            // New lines hop over the ones they cross. Files without the field keep plain crossings.
            connector.jumps = .arc
            action = .draw(connector)
        case .freeform, .polygon:
            newID = names.take(ShapeKind.path.rawValue)
            action = state.tool == .polygon ? .corner : .freeform
        }
        self.selection = selection
        self.wasSelected = wasSelected
    }

    private static func action(for handle: SelectionHandles.Kind, _ handles: SelectionHandles, _ page: Page, _ selection: Set<String>) -> Action? {
        if let frame = handles.frame {
            switch handle {
            case let .resize(x, y): return .resize(x: x, y: y, frame: frame)
            case .rotate: return .rotate(frame: frame)
            default: return nil
            }
        }
        switch page.objects.first(where: { selection.contains($0.id) }) {
        case let .shape(shape)?: return NodeDrag(shape, handle).map(Action.node)
        case let .connector(connector)?: return action(for: handle, on: connector)
        case nil: return nil
        }
    }

    private static func action(for handle: SelectionHandles.Kind, on connector: Connector) -> Action? {
        var connector = connector
        switch handle {
        case .connectorStart: return .connectorEnd(connector, isStart: true)
        case .connectorEnd: return .connectorEnd(connector, isStart: false)
        case let .bend(index): return .bend(connector, index: index)
        case let .newBend(leg):
            connector.points.insert(DrawingPoint(x: 0, y: 0), at: leg) // moved to the pointer before anyone sees it
            return .bend(connector, index: leg)
        default: return nil
        }
    }

    // MARK: Moving the pointer

    /// What a click here would do, for a pointer that moves without a button.
    public func hover(modifiers: Modifiers = []) -> Step { click(modifiers) }

    public mutating func move(to point: DrawingPoint, modifiers: Modifiers = []) -> Step {
        if !hasMoved, point.distance(to: start) < 3 * state.unit { return Step(selection: selection) }
        hasMoved = true
        if case .freeform = action, let last = trail.last, last.distance(to: point) >= 1.5 * state.unit { trail.append(point) }
        return step(to: point, modifiers, isFinal: false)
    }

    /// The button came up.
    public func end(at point: DrawingPoint, modifiers: Modifiers = []) -> Step {
        guard hasMoved else { return click(modifiers) }
        return step(to: point, modifiers, isFinal: true)
    }

    private func click(_ modifiers: Modifiers) -> Step {
        switch action {
        case let .move(clicked):
            let clicked = page.expanded([clicked])
            if extends { return Step(selection: wasSelected ? selection.subtracting(clicked) : selection) }
            return Step(selection: clicked)
        case .draw(nil):
            let size = state.tool == .shape(.text) ? CGSize(width: 160, height: 24) : CGSize(width: 160, height: 80)
            var box = CGRect(x: start.x, y: start.y, width: size.width, height: size.height)
            // A shape is put around the pointer; text starts at it.
            if state.tool != .shape(.text) { box = box.offsetBy(dx: -size.width / 2, dy: -size.height / 2) }
            let shift = snapper(excluding: [], modifiers).shift(for: box)
            return drawn(box.offsetBy(dx: shift.x, dy: shift.y), [])
        case .corner: return addCorner(at: start, modifiers)
        case .nothing: return Step(selection: selection, corners: state.corners)
        default:
            return Step(selection: selection)
        }
    }

    func snapper(excluding ids: Set<String>, _ modifiers: Modifiers) -> Snapper {
        Snapper(page, excluding: ids, modifiers.contains(.free) ? .off : state.snap)
    }

    private func step(to point: DrawingPoint, _ modifiers: Modifiers, isFinal: Bool) -> Step {
        switch action {
        case .move: move(by: point - start, modifiers)
        case let .resize(x, y, frame): resize(x, y, frame, to: point, modifiers)
        case let .rotate(frame): rotate(frame, to: point, modifiers)
        case .marquee: marquee(to: point)
        case .connectorEnd, .bend, .node: pointStep(to: point, modifiers, isFinal: isFinal)
        case .draw, .freeform, .corner: drawingStep(to: point, modifiers, isFinal: isFinal)
        case .nothing: Step(selection: selection, corners: state.corners)
        }
    }

    /// Moving one point: an end or bend of a connector, or a corner of a shape.
    private func pointStep(to point: DrawingPoint, _ modifiers: Modifiers, isFinal: Bool) -> Step {
        switch action {
        case let .connectorEnd(connector, isStart): moveEnd(of: connector, isStart: isStart, to: point, modifiers)
        case let .bend(connector, index): moveBend(of: connector, index, to: point, modifiers, isFinal: isFinal)
        case let .node(node): moveNode(node, to: point, modifiers, isFinal: isFinal)
        default: Step(selection: selection)
        }
    }

    private func drawingStep(to point: DrawingPoint, _ modifiers: Modifiers, isFinal: Bool) -> Step {
        switch action {
        case .draw(nil): drawShape(to: point, modifiers)
        case let .draw(connector?): drawConnector(connector, to: point, modifiers)
        case .freeform: drawFreeform(to: point, isFinal: isFinal)
        case .corner: addCorner(at: point, modifiers)
        default: Step(selection: selection)
        }
    }

    // MARK: Moving, resizing and turning

    private func move(by offset: DrawingPoint, _ modifiers: Modifiers) -> Step {
        var offset = offset
        if modifiers.contains(.constrain) {
            if abs(offset.x) > abs(offset.y) { offset = DrawingPoint(x: offset.x, y: 0) } else { offset = DrawingPoint(x: 0, y: offset.y) }
        }
        let box = page.bounds(of: selection)
        guard !box.isNull else { return Step(selection: selection) }
        let snapper = snapper(excluding: selection, modifiers)
        let shift = snapper.shift(for: box.offsetBy(dx: offset.x, dy: offset.y))
        if !modifiers.contains(.constrain) || offset.x != 0 { offset = DrawingPoint(x: offset.x + shift.x, y: offset.y) }
        if !modifiers.contains(.constrain) || offset.y != 0 { offset = DrawingPoint(x: offset.x, y: offset.y + shift.y) }
        return Step(
            commands: page.moving(selection, x: offset.x, y: offset.y), selection: selection,
            guides: snapper.guides(for: box.offsetBy(dx: offset.x, dy: offset.y)),
        )
    }

    static let smallest = 8.0

    private func resize(_ x: Double, _ y: Double, _ frame: RotatedRect, to point: DrawingPoint, _ modifiers: Modifiers) -> Step {
        let snapper = snapper(excluding: selection, modifiers)
        var point = point
        // The edges of a turned frame are not upright, so there is nothing for them to line up with.
        if frame.degrees == 0 { point = snapper.snapped(point) }
        let center = DrawingPoint(x: frame.x + frame.width / 2, y: frame.y + frame.height / 2)
        let local = point.turned(by: -frame.degrees, about: center)
        var width = x == 0.5 ? frame.width : x == 1 ? local.x - frame.x : frame.x + frame.width - local.x
        var height = y == 0.5 ? frame.height : y == 1 ? local.y - frame.y : frame.y + frame.height - local.y
        (width, height) = (max(Self.smallest, width), max(Self.smallest, height))
        if modifiers.contains(.constrain), x != 0.5, y != 0.5, frame.width > 0, frame.height > 0 {
            let scale = max(width / frame.width, height / frame.height)
            (width, height) = (frame.width * scale, frame.height * scale)
        }
        // The opposite corner or side stays where it is, also in a turned shape.
        let fixed = frame.point(atX: 1 - x, y: 1 - y)
        let toCenter = DrawingPoint(x: (x - 0.5) * width, y: (y - 0.5) * height).turned(by: frame.degrees, about: DrawingPoint(x: 0, y: 0))
        let middle = fixed + toCenter
        let box = CGRect(x: middle.x - width / 2, y: middle.y - height / 2, width: width, height: height)
        let commands: [EditCommand]
        if selection.count == 1, let id = selection.first, var shape = page.shape(id) {
            (shape.x, shape.y, shape.width, shape.height) = (box.minX, box.minY, box.width, box.height)
            commands = page.changing([id]) { $0 = .shape(shape) }
        } else {
            commands = page.stretching(selection, from: CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height), to: box)
        }
        return Step(commands: commands, selection: selection, guides: frame.degrees == 0 ? snapper.guides(for: CGRect(
            x: x == 0 ? box.minX : box.maxX, y: y == 0 ? box.minY : box.maxY, width: 0, height: 0,
        )) : [])
    }

    private func rotate(_ frame: RotatedRect, to point: DrawingPoint, _ modifiers: Modifiers) -> Step {
        let center = DrawingPoint(x: frame.x + frame.width / 2, y: frame.y + frame.height / 2)
        let offset = point - center
        guard offset.length > 0 else { return Step(selection: selection) }
        // The handle is above the shape, so straight up is 0°.
        var angle = DrawingShape.normalized(atan2(offset.x, -offset.y) * 180 / .pi)
        let step = modifiers.contains(.constrain) ? 15.0 : 45.0
        let round = (angle / step).rounded() * step
        if modifiers.contains(.constrain) || (!modifiers.contains(.free) && abs(round - angle) < 3) { angle = round }
        return Step(commands: page.turning(selection, by: angle.rounded() - frame.degrees, about: center), selection: selection)
    }

    private func marquee(to point: DrawingPoint) -> Step {
        let box = CGRect(around: [start, point])
        let inside = Set(page.editable.filter {
            let bounds = page.bounds(of: $0)
            return !bounds.isNull && box.contains(bounds)
        }.map(\.id))
        return Step(selection: selection.union(page.expanded(inside)), marquee: box)
    }
}

/// What a press does, for whoever carries it out.
public extension CanvasDrag {
    /// What the status bar calls it, for a press that does not draw.
    var name: String {
        switch action {
        case .move: "Move"
        case .resize: "Resize"
        case .rotate: "Rotate"
        case .connectorEnd: "Move Line End"
        case .bend: "Bend Line"
        case .node: "Edit Node"
        case .marquee: "Select"
        case .draw, .freeform, .corner, .nothing: "Draw"
        }
    }

    /// Whether the press took hold of something. On a touch screen an empty place scrolls instead.
    var holdsSomething: Bool {
        if case .marquee = action { false } else { true }
    }

    /// Whether the press is on something that was already selected, or draws something new.
    var holdsSelection: Bool {
        if case .move = action { wasSelected } else { holdsSomething }
    }

    /// Whether the press would draw, but the layer is hidden or locked.
    var isBlocked: Bool { if case .nothing = action { true } else { false } }
}
