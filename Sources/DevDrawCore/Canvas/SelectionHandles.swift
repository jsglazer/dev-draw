import CoreGraphics
import Foundation

/// The frame around what is selected, and the places on it that can be dragged. The canvas draws these, and `CanvasDrag` looks here for what was hit.
public struct SelectionHandles: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// A corner or side of the frame, as fractions of it: 0, 0.5 or 1.
        case resize(x: Double, y: Double)
        case rotate
        case connectorStart
        case connectorEnd
        case bend(Int)
        /// Halfway along a stretch of a connector. Dragging it makes a new bend.
        case newBend(Int)
    }

    public struct Handle: Equatable, Sendable {
        public let kind: Kind
        public let position: DrawingPoint
    }

    /// The four corners, or nothing for a single connector, which shows itself.
    public let frame: RotatedRect?
    public let handles: [Handle]

    /// - Parameter unit: the size of one point of the screen on the page, so that handles keep their size at any zoom.
    public init(_ page: Page, selection: Set<String>, unit: Double) {
        let selected = page.objects.filter { selection.contains($0.id) }
        if selected.count == 1, case let .connector(connector) = selected[0] {
            frame = nil
            guard let route = page.route(of: connector) else { handles = []; return }
            let bends = connector.points.enumerated().map { Handle(kind: .bend($0.offset), position: $0.element) }
            let middles = (0 ... connector.points.count).compactMap { leg in
                route.middle(ofLeg: leg).map { Handle(kind: .newBend(leg), position: $0) }
            }
            // Later ones win where they overlap: a very short line can still be taken by its ends.
            handles = middles + bends + [Handle(kind: .connectorStart, position: route.start), Handle(kind: .connectorEnd, position: route.end)]
            return
        }
        let box: RotatedRect
        if selected.count == 1, case let .shape(shape) = selected[0] {
            box = shape.frame
        } else {
            let bounds = page.bounds(of: selection)
            guard !bounds.isNull else { (frame, handles) = (nil, []); return }
            box = RotatedRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: bounds.height, degrees: 0)
        }
        frame = box
        // Too little room leaves out the handles in the middle of a side, so there is still something to move the shape by.
        let isWide = box.width > 30 * unit, isHigh = box.height > 30 * unit
        var places: [(Double, Double)] = []
        if isWide { places += [(0.5, 0), (0.5, 1)] }
        if isHigh { places += [(0, 0.5), (1, 0.5)] }
        places += [(0, 0), (1, 0), (0, 1), (1, 1)]
        let top = box.point(atX: 0.5, y: 0)
        let up = DrawingPoint(x: 0, y: -24 * unit).turned(by: box.degrees, about: DrawingPoint(x: 0, y: 0))
        handles = [Handle(kind: .rotate, position: top + up)] + places.map {
            Handle(kind: .resize(x: $0.0, y: $0.1), position: box.point(atX: $0.0, y: $0.1))
        }
    }

    func handle(at point: DrawingPoint, tolerance: Double) -> Handle? {
        handles.reversed().filter { $0.position.distance(to: point) <= tolerance }.min { $0.position.distance(to: point) < $1.position.distance(to: point) }
    }
}
