import CoreGraphics
import Foundation

/// Joining a new line to the loose ends of open paths, and merging a new shape into one it starts on.
extension Page {
    /// An open line whose first or last corner lies on a loose end of an open path becomes part of that path. If its other end lies on a loose end
    /// too, that path joins as well, or the path closes when it is its own other end.
    ///
    /// The path that is joined first keeps its ID and looks, so connectors stay attached. Those on a second path move over to it.
    /// - Returns: nil if neither end meets a loose end.
    func joining(_ corners: [DrawingPoint], tolerance: Double) -> (commands: [EditCommand], id: String)? {
        guard corners.count >= 2 else { return nil }
        var line = corners
        var joined: [DrawingShape] = []
        if let (path, atStart) = looseEnd(near: corners[0], tolerance: tolerance, excluding: []) {
            let points = path.nodePositions
            line = (atStart ? points.reversed() : points) + line.dropFirst()
            joined.append(path)
        }
        var isClosed = false
        if !joined.isEmpty, let first = line.first, let last = line.last, line.count > 3, first.distance(to: last) <= tolerance {
            isClosed = true
            line.removeLast()
        } else if let last = line.last, let (path, atStart) = looseEnd(near: last, tolerance: tolerance, excluding: Set(joined.map(\.id))) {
            let points = path.nodePositions
            line += (atStart ? points : points.reversed()).dropFirst()
            joined.append(path)
        }
        guard let base = joined.first, line.count <= DrawingLimits.maxPoints else { return nil }
        var shape = base.withNodes(line)
        if isClosed {
            shape.isClosed = true
            shape.fill = shape.fill ?? DrawingDefaults.fill
        }
        var commands: [EditCommand] = [.update(.shape(shape))]
        if joined.count == 2 {
            let gone = joined[1].id
            commands += changing(Set(objects.map(\.id))) { object in
                guard case var .connector(connector) = object else { return }
                if connector.from.shapeID == gone { connector.from.place = .nearestSide(of: base.id) }
                if connector.to.shapeID == gone { connector.to.place = .nearestSide(of: base.id) }
                object = .connector(connector)
            }
            commands.append(.remove(id: gone))
        }
        return (commands, base.id)
    }

    /// The open path, front first, with a loose end nearest a point, and whether that end is its first corner.
    private func looseEnd(near point: DrawingPoint, tolerance: Double, excluding ids: Set<String>) -> (DrawingShape, Bool)? {
        var best: (shape: DrawingShape, atStart: Bool, distance: Double)?
        for case let .shape(shape) in editable.reversed() where !ids.contains(shape.id) {
            guard let ends = shape.looseEnds else { continue }
            for (end, atStart) in [(ends.first, true), (ends.last, false)] {
                let distance = end.distance(to: point)
                if distance <= tolerance, distance < best?.distance ?? .infinity { best = (shape, atStart, distance) }
            }
        }
        return best.map { ($0.shape, $0.atStart) }
    }

    /// A new shape that starts on a corner of another one, as one outline with it. Only the outer edge stays: lines inside the two disappear.
    ///
    /// The shape that was there keeps its ID and looks and becomes a closed path. Nothing is inserted.
    /// - Returns: nil if no shape has a corner there, or the two do not touch along more than a point.
    func merging(_ shape: DrawingShape, startedAt start: DrawingPoint, tolerance: Double) -> (command: EditCommand, id: String)? {
        guard shape.canMerge else { return nil }
        for case let .shape(other) in editable.reversed() where other.id != shape.id && other.canMerge {
            guard other.snapCorners.contains(where: { $0.distance(to: start) <= max(tolerance, 0.01) }) else { continue }
            let parts = other.placedOutline.union(shape.placedOutline, using: .winding).polylines()
            guard parts.count == 1, parts[0].isClosed, let first = parts[0].points.first else { return nil }
            // Corners in the middle of a straight side are left out.
            let points = Array(FreeformLine.simplified(parts[0].points + [first], tolerance: 0.01).dropLast())
            guard points.count >= 3, points.count <= DrawingLimits.maxPoints else { return nil }
            var merged = other.withNodes(points)
            (merged.isClosed, merged.isSmooth) = (true, false)
            return (.update(.shape(merged)), other.id)
        }
        return nil
    }
}

extension DrawingShape {
    /// Whether the shape has an inside that can become part of another outline.
    var canMerge: Bool {
        switch kind {
        case .rectangle, .ellipse, .diamond, .triangle, .parallelogram: true
        case .path: isClosed
        case .cylinder, .text, .image: false
        }
    }
}
