import CoreGraphics
import Foundation

public extension Page {
    /// The page's paper, or nil if it is an infinite canvas.
    var sheet: CGRect? { paper.map { CGRect(x: 0, y: 0, width: $0.width, height: $0.height) } }

    /// How far the canvas can be scrolled. Past the drawing there is always more room, so an infinite canvas has no edge to run into.
    var area: RotatedRect {
        let home = home, room = paper == nil ? 2000.0 : 60
        return RotatedRect(x: home.x - room, y: home.y - room, width: home.width + 2 * room, height: home.height + 2 * room, degrees: 0)
    }

    /// What a drawing shows when it opens: its paper, or a part of the canvas of a standard size, made larger if objects stick out of it.
    var home: RotatedRect {
        let sheet = sheet ?? CGRect(x: 0, y: 0, width: 1180, height: 820)
        let margin = 40.0
        var area = sheet
        for object in objects {
            let box = bounds(of: object)
            for point in [box.origin, CGPoint(x: box.maxX, y: box.maxY)] where !box.isNull && !sheet.insetBy(dx: -0.001, dy: -0.001).contains(point) {
                area = area.union(CGRect(origin: point, size: .zero).insetBy(dx: -margin, dy: -margin))
            }
        }
        area = area.integral
        return RotatedRect(x: area.minX, y: area.minY, width: area.width, height: area.height, degrees: 0)
    }

    /// The smallest upright rectangle around an object, without its line width and text.
    internal func bounds(of object: DrawingObject) -> CGRect {
        switch object {
        case let .shape(shape): shape.bounds
        case let .connector(connector): route(of: connector)?.bounds ?? .null
        }
    }

    internal func bounds(of ids: Set<String>) -> CGRect {
        objects.filter { ids.contains($0.id) }.reduce(.null) { $0.union(bounds(of: $1)) }
    }

    /// The object at a point. Those on hidden and locked layers are passed over.
    ///
    /// The inside of a shape without a fill counts only if nothing else is there, so a frame drawn around other shapes does not get in their way.
    /// - Parameters:
    ///   - tolerance: how far beside a line still counts.
    ///   - labelSize: the space the label of a connector takes, for which only the text layout knows the answer.
    func object(at point: DrawingPoint, tolerance: Double, labelSize: (Connector) -> CGSize? = { _ in nil }) -> DrawingObject? {
        var fallback: DrawingObject?
        for object in editable.reversed() {
            switch object {
            case let .shape(shape):
                switch shape.hit(point, tolerance: tolerance) {
                case .solid: return object
                case .hollow: fallback = fallback ?? object
                case .none: break
                }
            case let .connector(connector):
                guard let route = route(of: connector) else { continue }
                if route.distance(to: point) <= max(tolerance, connector.stroke.width / 2) { return object }
                if let size = labelSize(connector) {
                    let offset = point - route.middle
                    if abs(offset.x) <= size.width / 2, abs(offset.y) <= size.height / 2 { return object }
                }
            }
        }
        return fallback
    }
}

extension DrawingShape {
    enum Hit { case none, hollow, solid }

    /// The smallest upright rectangle around the turned frame.
    var bounds: CGRect { CGRect(around: frame.corners) }
    var center: DrawingPoint { DrawingPoint(x: x + width / 2, y: y + height / 2) }

    func hit(_ point: DrawingPoint, tolerance: Double) -> Hit {
        let local = point.turned(by: -rotation, about: center).cgPoint
        let reach = max(tolerance, stroke.width / 2)
        guard CGRect(x: x, y: y, width: width, height: height).insetBy(dx: -reach, dy: -reach).contains(local) else { return .none }
        // The whole frame of a text shape or picture is its inside, though it has no outline to show for it.
        if kind == .text || kind == .image { return .solid }
        let outline = outline
        if outline.copy(strokingWithWidth: 2 * reach, lineCap: .round, lineJoin: .round, miterLimit: 1).contains(local) { return .solid }
        guard kind != .path || isClosed, outline.contains(local) else { return .none }
        return fill == nil && label.text.isEmpty ? .hollow : .solid
    }
}
