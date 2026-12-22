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

    /// A new shape that is drawn from a corner of another one, or that has two of its own corners on corners of it, as one outline with it. Only the
    /// outer edge stays: lines inside the two disappear.
    ///
    /// The shape that was there keeps its ID and looks and becomes a closed path. Nothing is inserted.
    /// - Parameter corners: those of the new shape, first the one it was started at.
    /// - Returns: nil if no shape has a corner there, or the two do not touch along more than a point.
    func merging(_ shape: DrawingShape, drawnAt corners: [DrawingPoint], tolerance: Double) -> (command: EditCommand, id: String)? {
        guard shape.canMerge else { return nil }
        for other in shapes(touching: corners, tolerance: tolerance) where other.id != shape.id {
            guard var merged = other.united(with: [shape]) else { continue }
            merged.mergedFrom = [.shape(other), .shape(shape)]
            return (.update(.shape(merged)), other.id)
        }
        return nil
    }

    /// An open line that starts and ends on the outline of the same shape, at least once on a corner. The area between them becomes part of the shape.
    /// - Parameter line: the line as a shape.
    func merging(line: DrawingShape, through corners: [DrawingPoint], tolerance: Double) -> (command: EditCommand, id: String)? {
        guard let first = corners.first, let last = corners.last else { return nil }
        for other in shapes(touching: [first], tolerance: tolerance) + shapes(touching: [last], tolerance: tolerance) {
            guard let outline = other.placedOutline.polylines().first(where: \.isClosed)?.points else { continue }
            // The way that goes around less comes first: the other one goes around the whole shape.
            let areas = outline.ways(from: last, to: first).map { corners + $0 }.filter { 3 ... DrawingLimits.maxPoints ~= $0.count }
                .sorted { $0.area < $1.area }
            for area in areas {
                var part = line.withNodes(area)
                (part.isClosed, part.isSmooth, part.fill) = (true, false, DrawingDefaults.fill)
                // A line on the edge or inside adds nothing, so it stays a line.
                guard var merged = other.united(with: [part]), merged.nodePositions.area > outline.area + 1 else { continue }
                merged.mergedFrom = [.shape(other), .shape(part)]
                return (.update(.shape(merged)), other.id)
            }
        }
        return nil
    }

    /// The shapes that can be merged and have a corner where the first of some points is, or where two of them are. The front one comes first.
    func shapes(touching points: [DrawingPoint], tolerance: Double) -> [DrawingShape] {
        editable.reversed().compactMap { object in
            guard case let .shape(shape) = object, shape.canMerge, let first = points.first else { return nil }
            let corners = shape.snapCorners
            func isCorner(_ point: DrawingPoint) -> Bool { corners.contains { $0.distance(to: point) <= max(tolerance, 0.01) } }
            return isCorner(first) || points.count(where: isCorner) > 1 ? shape : nil
        }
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

private extension [DrawingPoint] {
    /// The size of the polygon with these corners.
    var area: Double {
        abs(indices.reduce(0) { sum, index in
            let next = self[(index + 1) % count]
            return sum + self[index].x * next.y - next.x * self[index].y
        }) / 2
    }
}
