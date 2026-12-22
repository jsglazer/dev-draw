import CoreGraphics
import Foundation

/// Merging selected shapes into one outline, and taking them apart again.
///
/// The merged shape keeps what it was made of in `mergedFrom`, first the shape whose place it took, so it can be taken apart at any time, also after
/// the drawing was saved, moved, resized or turned.
public extension Page {
    private func shapes(_ ids: Set<String>) -> [DrawingShape] {
        stacked.compactMap { if case let .shape(shape) = $0, ids.contains(shape.id) { shape } else { nil } }
    }

    /// Whether the selection is something that could become one shape. Whether the shapes touch is found out only by merging them.
    func canMerge(_ ids: Set<String>) -> Bool {
        let shapes = shapes(ids)
        return shapes.count > 1 && shapes.allSatisfy(\.canMerge)
    }

    /// Makes one outline of several shapes. The one at the back keeps its ID and looks, and gets the text of all.
    ///
    /// Connectors attached to the others move over to it. Those that join two of the merged shapes go, until the shapes are taken apart.
    /// - Returns: nil if the shapes do not all touch, or leave a hole between them.
    func merging(_ ids: Set<String>) -> (commands: [EditCommand], id: String)? {
        guard canMerge(ids) else { return nil }
        let shapes = shapes(ids), base = shapes[0], others = Array(shapes.dropFirst())
        guard var merged = base.united(with: others) else { return nil }
        let gone = Set(others.map(\.id)), all = gone.union([base.id])
        let attached = objects.compactMap { object -> Connector? in
            if case let .connector(connector) = object, !all.isDisjoint(with: connector.targets) { connector } else { nil }
        }
        let inner = attached.filter { $0.targets.count == 2 && all.isSuperset(of: $0.targets) }
        merged.mergedFrom = shapes.map(DrawingObject.shape) + attached.map(DrawingObject.connector)
        let text = shapes.map(\.label.text).filter { !$0.isEmpty }.joined(separator: "\n")
        if text.utf16.count <= LabelLimits.maxLabelLength { merged.label.text = text }

        var commands = inner.map { EditCommand.remove(id: $0.id) }
        for var connector in attached where !inner.contains(connector) {
            connector.moveEnds(on: all) { _, _ in .nearestSide(of: base.id) }
            commands.append(.update(.connector(connector)))
        }
        commands += gone.sorted().map { .remove(id: $0) }
        return (commands + [.update(.shape(merged))], base.id)
    }

    func canUnmerge(_ ids: Set<String>) -> Bool { shapes(ids).contains { !$0.mergedFrom.isEmpty } }
}

public extension Drawing {
    /// Brings back the shapes that merged ones were made of, where the merged one is now and as large as it is now.
    /// - Returns: the commands, and the IDs of the shapes that came back.
    func unmerging(_ ids: Set<String>, on page: Page) -> (commands: [EditCommand], ids: Set<String>) {
        var names = names, commands: [EditCommand] = [], found: Set<String> = []
        // Each works on what the one before has left.
        for id in page.stacked.map(\.id) where ids.contains(id) {
            guard let step = applying(commands).page(page.id).unmerging(id, &names) else { continue }
            commands += step.commands
            found.formUnion(step.ids)
        }
        return (commands, found)
    }
}

private extension Page {
    func unmerging(_ id: String, _ names: inout FreshNames) -> (commands: [EditCommand], ids: Set<String>)? {
        guard let place = objects.firstIndex(where: { $0.id == id }), case let .shape(merged) = objects[place], !merged.mergedFrom.isEmpty else { return nil }
        let parts = merged.partsInPlace
        guard case let .shape(first)? = parts.first else { return nil }
        // An ID may be in use again by now, such as by a copy of the merged shape that was taken apart first.
        var newIDs = [first.id: id]
        for part in parts.dropFirst() { newIDs[part.id] = names.take(part.id, ifUsed: part.stem) }

        var commands: [EditCommand] = [], ids: Set<String> = [], index = place
        for case let .shape(part) in parts {
            var shape = part.copy(id: newIDs[part.id] ?? part.id)
            shape.layer = merged.layer
            shape.group = merged.group == first.group ? part.group : merged.group
            ids.insert(shape.id)
            commands.append(index == place ? .update(.shape(shape)) : .insert(.shape(shape), page: self.id, index: index))
            index += 1
        }
        let originals = Set(parts.compactMap { if case let .shape(shape) = $0 { shape.id } else { nil } })
        var restored: Set<String> = []
        for case let .connector(part) in parts {
            if part.targets.count == 2, originals.isSuperset(of: part.targets) {
                var connector = part.copy(id: newIDs[part.id] ?? part.id)
                connector.moveEnds(on: originals) { target, place in place.moved(to: newIDs[target] ?? target) }
                connector.layer = merged.layer
                connector.group = merged.group == first.group ? part.group : merged.group
                commands.append(.insert(.connector(connector), page: self.id, index: index))
                index += 1
            } else if case let .connector(current)? = objects.first(where: { $0.id == part.id }), current.targets.contains(id) {
                let connector = current.reattached(like: part, on: id, newIDs)
                commands.append(.update(.connector(connector)))
                restored.insert(connector.id)
            }
        }
        // Lines that were attached after merging stay on the shape that has the ID. A fixed place on the merged outline means nothing there.
        for case var .connector(connector) in objects where connector.targets.contains(id) && !restored.contains(connector.id) {
            connector.moveEnds(on: [id]) { _, _ in .nearestSide(of: id) }
            commands.append(.update(.connector(connector)))
        }
        return (commands, ids)
    }
}

private extension Connector {
    /// Puts the ends that are on a merged shape back where they were on its parts.
    func reattached(like old: Connector, on id: String, _ newIDs: [String: String]) -> Connector {
        var new = self
        if from.shapeID == id, let target = old.from.shapeID, let part = newIDs[target] { new.from.place = old.from.place.moved(to: part) }
        if to.shapeID == id, let target = old.to.shapeID, let part = newIDs[target] { new.to.place = old.to.place.moved(to: part) }
        return new
    }
}

extension DrawingShape {
    /// One outline of this shape and others, with the looks of this one. Only the outer edge stays: lines inside disappear.
    /// - Returns: nil if they do not all touch along more than a point, or leave a hole.
    func united(with others: [DrawingShape]) -> DrawingShape? {
        var outlines = ([self] + others).map { $0.placedOutline.polylines().filter(\.isClosed).map(\.points) }
        // Places in the file are rounded, so sides that two shapes have in common may lie a hair apart. That would leave a slit between them.
        for index in outlines.indices.dropFirst() {
            var outline = outlines[index]
            for before in 0 ..< index { [DrawingPoint].weld(&outlines[before], &outline) }
            outlines[index] = outline
        }
        let paths = outlines.map { CGPath.polygons($0) }
        guard let start = paths.first else { return nil }
        let parts = paths.dropFirst().reduce(start) { $0.union($1, using: .winding) }.polylines()
        guard parts.count == 1, parts[0].isClosed, let first = parts[0].points.first else { return nil }
        // Corners in the middle of a straight side are left out.
        let points = Array(FreeformLine.simplified(parts[0].points + [first], tolerance: 0.01).dropLast())
        guard points.count >= 3, points.count <= DrawingLimits.maxPoints else { return nil }
        var merged = withNodes(points)
        (merged.isClosed, merged.isSmooth) = (true, false)
        return merged
    }

    /// What the shape was made of, moved, stretched and turned the way the whole has been since.
    fileprivate var partsInPlace: [DrawingObject] {
        let shapes = mergedFrom.compactMap { if case let .shape(shape) = $0 { shape } else { nil } }
        guard let base = shapes.first, let old = base.united(with: Array(shapes.dropFirst())) else { return mergedFrom }
        let isSame = [old.x - x, old.y - y, old.width - width, old.height - height, old.rotation - rotation].allSatisfy { abs($0) < 0.02 }
        if isSame { return mergedFrom }
        let ids = Set(mergedFrom.map(\.id)), from = old.center, to = center
        var page = Page(id: "", objects: mergedFrom)
        func apply(_ commands: [EditCommand]) {
            for case let .update(object) in commands { if let index = page.objects.firstIndex(where: { $0.id == object.id }) { page.objects[index] = object } }
        }
        apply(page.turning(ids, by: -old.rotation, about: from))
        apply(page.stretching(
            ids, from: CGRect(x: old.x, y: old.y, width: old.width, height: old.height), to: CGRect(x: x, y: y, width: width, height: height),
        ))
        apply(page.turning(ids, by: rotation, about: to))
        return page.objects
    }
}

private extension Connector {
    mutating func moveEnds(on shapes: Set<String>, _ place: (String, ConnectorEnd.Place) -> ConnectorEnd.Place) {
        if let id = from.shapeID, shapes.contains(id) { from.place = place(id, from.place) }
        if let id = to.shapeID, shapes.contains(id) { to.place = place(id, to.place) }
    }
}

private extension ConnectorEnd.Place {
    /// The same place on a shape that has another ID.
    func moved(to id: String) -> ConnectorEnd.Place {
        switch self {
        case .nearestSide: .nearestSide(of: id)
        case let .fixed(_, at): .fixed(on: id, at: at)
        case .free: self
        }
    }
}

private extension CGPath {
    static func polygons(_ polygons: [[DrawingPoint]]) -> CGPath {
        let path = CGMutablePath()
        for points in polygons where points.count > 2 {
            path.addLines(between: points.map(\.cgPoint))
            path.closeSubpath()
        }
        return path
    }
}

/// A polygon as its corners.
extension [DrawingPoint] {
    /// Closer than anyone could draw on purpose, and more than rounding adds up to.
    private static let hair = 0.1

    /// Makes the sides that two outlines have in common exactly the same, with the same corners. Only corners of the second one move.
    fileprivate static func weld(_ first: inout [[DrawingPoint]], _ second: inout [[DrawingPoint]]) {
        for a in first.indices {
            for b in second.indices {
                second[b] = second[b].map { point in
                    first[a].min { $0.distance(to: point) < $1.distance(to: point) }.flatMap { $0.distance(to: point) <= hair ? $0 : nil } ?? point
                }
                second[b] = first[a].addCorners(of: second[b])
                second[b].addCorners(of: first[a], bends: true)
            }
        }
    }

    /// Adds the corners of another outline that lie on a side of this one.
    /// - Parameter bends: whether the side goes to the corners, instead of the corners to the side.
    /// - Returns: the other outline, with its corners where they were added.
    @discardableResult
    private mutating func addCorners(of other: [DrawingPoint], bends: Bool = false) -> [DrawingPoint] {
        var other = other
        var added: [Int: [DrawingPoint]] = [:]
        for index in other.indices where !contains(other[index]) {
            let sides = indices.map { side in (side, other[index].nearest(onLineFrom: self[side], to: self[(side + 1) % count])) }
            guard let (side, place) = sides.min(by: { $0.1.distance(to: other[index]) < $1.1.distance(to: other[index]) }),
                  place.distance(to: other[index]) <= Self.hair else { continue }
            if !bends { other[index] = place }
            added[side, default: []].append(other[index])
        }
        guard !added.isEmpty else { return other }
        self = indices.flatMap { side in
            [self[side]] + (added[side] ?? []).sorted { $0.distance(to: self[side]) < $1.distance(to: self[side]) }
        }
        return other
    }

    /// The two ways along a closed outline from one place on it to another, without these places.
    func ways(from start: DrawingPoint, to end: DrawingPoint) -> [[DrawingPoint]] {
        var outline = self
        let ends = outline.addCorners(of: [start, end])
        guard let from = outline.firstIndex(of: ends[0]), let to = outline.firstIndex(of: ends[1]), from != to else { return [] }
        let turned = Array(outline[from...] + outline[..<from]), place = (to - from + outline.count) % outline.count
        return [Array(turned[1 ..< place]), turned[(place + 1)...].reversed()]
    }
}
