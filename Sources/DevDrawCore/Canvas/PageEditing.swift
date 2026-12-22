import CoreGraphics
import Foundation

/// Changes to several objects at once. Each returns the commands that carry it out, and changes nothing itself.
public extension Page {
    private var shapes: [DrawingShape] { objects.compactMap { if case let .shape(shape) = $0 { shape } else { nil } } }

    /// Only what differs becomes a command.
    private func updates(_ new: [DrawingObject]) -> [EditCommand] {
        let old = Dictionary(uniqueKeysWithValues: objects.map { ($0.id, $0) })
        return new.filter { old[$0.id] != $0 }.map(EditCommand.update)
    }

    /// Changes the given objects, such as their colours.
    func changing(_ ids: Set<String>, _ change: (inout DrawingObject) -> Void) -> [EditCommand] {
        updates(objects.filter { ids.contains($0.id) }.map { object in
            var new = object
            change(&new)
            return new
        })
    }

    // MARK: Selecting

    /// The objects together with the rest of their groups, as far as they can be selected.
    func expanded(_ ids: Set<String>) -> Set<String> {
        let objects = editable
        let groups = Set(objects.filter { ids.contains($0.id) }.compactMap(\.group))
        return Set(objects.filter { ids.contains($0.id) || $0.group.map(groups.contains) == true }.map(\.id))
    }

    // MARK: Moving

    func moving(_ ids: Set<String>, x: Double, y: Double) -> [EditCommand] {
        moving(Dictionary(uniqueKeysWithValues: ids.map { ($0, DrawingPoint(x: x, y: y)) }))
    }

    /// Attached ends follow their shapes by themselves. Bend points follow if the connector is moved, or both shapes it joins move together.
    private func moving(_ offsets: [String: DrawingPoint]) -> [EditCommand] {
        updates(objects.map { object in
            switch object {
            case var .shape(shape):
                guard let offset = offsets[shape.id] else { return object }
                shape.x += offset.x
                shape.y += offset.y
                return .shape(shape)
            case var .connector(connector):
                let ends = connector.targets.map { offsets[$0] }
                let together = ends.count == 2 && ends[0] == ends[1] ? ends[0] : nil
                guard let offset = offsets[connector.id] ?? together else { return object }
                connector.transform { $0 + offset }
                return .connector(connector)
            }
        })
    }

    // MARK: Turning and resizing several objects

    internal func turning(_ ids: Set<String>, by degrees: Double, about center: DrawingPoint) -> [EditCommand] {
        changing(ids) { object in
            switch object {
            case var .shape(shape):
                let new = shape.center.turned(by: degrees, about: center)
                shape.x = new.x - shape.width / 2
                shape.y = new.y - shape.height / 2
                shape.rotation = DrawingShape.normalized(shape.rotation + degrees)
                object = .shape(shape)
            case var .connector(connector):
                connector.transform { $0.turned(by: degrees, about: center) }
                object = .connector(connector)
            }
        }
    }

    /// Stretches everything from one upright rectangle to another.
    internal func stretching(_ ids: Set<String>, from old: CGRect, to new: CGRect) -> [EditCommand] {
        let scaleX = old.width > 0 ? new.width / old.width : 1, scaleY = old.height > 0 ? new.height / old.height : 1
        func place(_ point: DrawingPoint) -> DrawingPoint {
            DrawingPoint(x: new.minX + (point.x - old.minX) * scaleX, y: new.minY + (point.y - old.minY) * scaleY)
        }
        return changing(ids) { object in
            switch object {
            case var .shape(shape):
                let center = place(shape.center), angle = shape.rotation * .pi / 180
                // A turned shape keeps its angle, so each side takes as much of both factors as it points that way.
                shape.width = max(1, shape.width * hypot(scaleX * cos(angle), scaleY * sin(angle)))
                shape.height = max(1, shape.height * hypot(scaleX * sin(angle), scaleY * cos(angle)))
                shape.x = center.x - shape.width / 2
                shape.y = center.y - shape.height / 2
                object = .shape(shape)
            case var .connector(connector):
                connector.transform(place)
                object = .connector(connector)
            }
        }
    }

    // MARK: Removing and adding

    /// Connectors go together with a shape they are attached to.
    func removing(_ ids: Set<String>) -> [EditCommand] {
        var connectors: [String] = [], shapes: [String] = []
        for object in objects {
            switch object {
            case let .shape(shape): if ids.contains(shape.id) { shapes.append(shape.id) }
            case let .connector(connector): if ids.contains(connector.id) || !ids.isDisjoint(with: connector.targets) { connectors.append(connector.id) }
            }
        }
        // Connectors first: a shape cannot be removed while one is attached to it.
        return (connectors + shapes).map(EditCommand.remove)
    }

    /// Copies of objects that can stand on their own. An end on a shape that is not copied becomes a point.
    func copies(of ids: Set<String>) -> [DrawingObject] {
        objects.filter { ids.contains($0.id) }.map { object in
            guard case var .connector(connector) = object, let route = route(of: connector) else { return object }
            if let target = connector.from.shapeID, !ids.contains(target) { connector.from.place = .free(route.start) }
            if let target = connector.to.shapeID, !ids.contains(target) { connector.to.place = .free(route.end) }
            return .connector(connector)
        }
    }

    // MARK: Order and groups

    enum Layer: CaseIterable, Sendable { case front, forward, backward, back }

    func moving(_ ids: Set<String>, to layer: Layer) -> [EditCommand] {
        let stacked = stacked
        var order = stacked.map(\.id)
        let layers = stacked.map { self.layer(of: $0).id }
        // Objects next to each other on different layers never trade places.
        func canSwap(_ index: Int, _ other: Int) -> Bool { layers[index] == layers[other] && ids.contains(order[index]) && !ids.contains(order[other]) }
        let moved = order.filter(ids.contains), others = order.filter { !ids.contains($0) }
        switch layer {
        case .front: order = others + moved
        case .back: order = moved + others
        case .forward:
            for index in order.indices.dropLast().reversed() where canSwap(index, index + 1) {
                order.swapAt(index, index + 1)
            }
        case .backward:
            for index in order.indices.dropFirst() where canSwap(index, index - 1) { order.swapAt(index, index - 1) }
        }
        // To the front or back of all is to the front or back of its own layer.
        let places = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
        let inLayers = self.stacked(stacked.sorted { places[$0.id] ?? 0 < places[$1.id] ?? 0 }).map(\.id)
        return inLayers == stacked.map(\.id) ? [] : ordering(inLayers)
    }

    func grouping(_ ids: Set<String>) -> [EditCommand] {
        var names = FreshNames(objects.compactMap(\.group))
        let name = names.take("group")
        return ids.count > 1 ? changing(ids) { $0.group = name } : []
    }

    func ungrouping(_ ids: Set<String>) -> [EditCommand] { changing(ids) { $0.group = nil } }

    // MARK: Lining up

    enum Alignment: CaseIterable, Sendable { case left, center, right, top, middle, bottom }
    enum Axis: Sendable { case horizontal, vertical }

    /// What moves as one when things are lined up: a group, or an object of its own. Attached connectors follow their shapes.
    private func units(_ ids: Set<String>) -> [(ids: Set<String>, bounds: CGRect)] {
        var units: [Set<String>] = [], groups: [String: Int] = [:]
        for object in objects where ids.contains(object.id) {
            if case let .connector(connector) = object, object.group == nil, !connector.targets.isEmpty { continue }
            if let group = object.group, let index = groups[group] {
                units[index].insert(object.id)
            } else {
                if let group = object.group { groups[group] = units.count }
                units.append([object.id])
            }
        }
        return units.map { ($0, bounds(of: $0)) }.filter { !$0.1.isNull }
    }

    /// Whether there is enough selected to line up, or to spread out.
    func unitCount(_ ids: Set<String>) -> Int { units(ids).count }

    func aligning(_ ids: Set<String>, _ alignment: Alignment) -> [EditCommand] {
        let units = units(ids)
        guard units.count > 1 else { return [] }
        let all = units.reduce(CGRect.null) { $0.union($1.bounds) }
        return moving(units) { box in
            switch alignment {
            case .left: DrawingPoint(x: all.minX - box.minX, y: 0)
            case .center: DrawingPoint(x: all.midX - box.midX, y: 0)
            case .right: DrawingPoint(x: all.maxX - box.maxX, y: 0)
            case .top: DrawingPoint(x: 0, y: all.minY - box.minY)
            case .middle: DrawingPoint(x: 0, y: all.midY - box.midY)
            case .bottom: DrawingPoint(x: 0, y: all.maxY - box.maxY)
            }
        }
    }

    /// Makes the gaps between neighbours equal. The outermost two stay where they are.
    func distributing(_ ids: Set<String>, _ axis: Axis) -> [EditCommand] {
        let isHorizontal = axis == .horizontal
        func start(_ box: CGRect) -> Double { isHorizontal ? box.minX : box.minY }
        func size(_ box: CGRect) -> Double { isHorizontal ? box.width : box.height }
        let units = units(ids).sorted { start($0.bounds) + size($0.bounds) / 2 < start($1.bounds) + size($1.bounds) / 2 }
        guard units.count > 2, let first = units.first, let last = units.last else { return [] }
        let room = start(last.bounds) + size(last.bounds) - start(first.bounds) - units.reduce(0) { $0 + size($1.bounds) }
        let gap = room / Double(units.count - 1)
        var position = start(first.bounds)
        return moving(units) { box in
            defer { position += size(box) + gap }
            let offset = position - start(box)
            return isHorizontal ? DrawingPoint(x: offset, y: 0) : DrawingPoint(x: 0, y: offset)
        }
    }

    private func moving(_ units: [(ids: Set<String>, bounds: CGRect)], _ offset: (CGRect) -> DrawingPoint) -> [EditCommand] {
        var offsets: [String: DrawingPoint] = [:]
        for unit in units {
            let offset = offset(unit.bounds)
            for id in unit.ids { offsets[id] = offset }
        }
        return moving(offsets)
    }
}

extension Connector {
    /// Changes the positions that belong to the connector itself: bend points and free ends.
    mutating func transform(_ change: (DrawingPoint) -> DrawingPoint) {
        points = points.map(change)
        if case let .free(point) = from.place { from.place = .free(change(point)) }
        if case let .free(point) = to.place { to.place = .free(change(point)) }
    }
}

extension DrawingShape {
    /// The same angle, from just above -180 up to 180.
    static func normalized(_ degrees: Double) -> Double {
        let rest = degrees.remainder(dividingBy: 360)
        return rest <= -180 ? rest + 360 : rest
    }
}

/// Makes names such as `rectangle-3`. They depend only on the names in use, so the same steps always give the same file.
struct FreshNames {
    private var used: Set<String>
    /// Below these, every number is taken.
    private var lowest: [String: Int] = [:]
    init(_ used: [String]) { self.used = Set(used) }

    mutating func take(_ stem: String) -> String {
        var number = lowest[stem] ?? 1
        while !used.insert("\(stem)-\(number)").inserted { number += 1 }
        lowest[stem] = number + 1
        return "\(stem)-\(number)"
    }

    /// The name itself if nothing has it, or else a new one.
    mutating func take(_ name: String, ifUsed stem: String) -> String { used.insert(name).inserted ? name : take(stem) }
}

public extension Drawing {
    internal var names: FreshNames { FreshNames(pages.map(\.id) + pages.flatMap { $0.objects.map(\.id) }) }

    /// Adds objects to the front of their layer under IDs and group names of their own, for pasting and duplicating.
    /// - Parameter layer: where they go. Nil leaves each on its own layer.
    /// - Returns: the commands and the new IDs.
    func adding(_ objects: [DrawingObject], to page: Page, layer: String? = nil, x: Double, y: Double) -> (commands: [EditCommand], ids: Set<String>) {
        var names = names, groupNames = FreshNames(page.objects.compactMap(\.group))
        var ids: [String: String] = [:], groups: [String: String] = [:]
        for object in objects {
            ids[object.id] = names.take(object.stem)
            if let group = object.group, groups[group] == nil { groups[group] = groupNames.take("group") }
        }
        let offset = DrawingPoint(x: x, y: y)
        func end(_ end: ConnectorEnd) -> ConnectorEnd {
            var end = end
            switch end.place {
            case let .nearestSide(id): end.place = .nearestSide(of: ids[id] ?? id)
            case let .fixed(id, at): end.place = .fixed(on: ids[id] ?? id, at: at)
            case .free: break
            }
            return end
        }
        let copies = objects.map { object -> DrawingObject in
            let id = ids[object.id] ?? object.id
            var copy: DrawingObject
            switch object {
            case let .shape(shape):
                var new = shape.copy(id: id)
                new.x += x
                new.y += y
                copy = .shape(new)
            case let .connector(connector):
                var new = connector.copy(id: id)
                (new.from, new.to) = (end(connector.from), end(connector.to))
                new.transform { $0 + offset }
                copy = .connector(new)
            }
            copy.group = object.group.flatMap { groups[$0] }
            copy.layer = layer ?? object.layer
            return copy
        }
        // Shapes first, because a connector needs the shapes it is attached to. Then everything goes back into its own order.
        let isShape = { (object: DrawingObject) in if case .shape = object { true } else { false } }
        let commands = (copies.filter(isShape) + copies.filter { !isShape($0) }).map { EditCommand.insert($0, page: page.id, index: .max) }
        let order = EditCommand.reorder(page: page.id, ids: page.objects.map(\.id) + copies.map(\.id))
        return (copies.isEmpty ? [] : commands + [order], Set(copies.map(\.id)))
    }
}

extension DrawingObject {
    /// What the ID of a copy starts with.
    var stem: String {
        switch self {
        case let .shape(shape): shape.kind.rawValue
        case .connector: Connector.typeName
        }
    }
}

extension DrawingShape {
    func copy(id: String) -> DrawingShape {
        var copy = DrawingShape(id: id, kind: kind, x: x, y: y, width: width, height: height)
        (copy.rotation, copy.points, copy.isClosed, copy.isSmooth) = (rotation, points, isClosed, isSmooth)
        (copy.fill, copy.stroke, copy.radius, copy.label, copy.image) = (fill, stroke, radius, label, image)
        (copy.verticalAlignment, copy.padding, copy.extra) = (verticalAlignment, padding, extra)
        (copy.name, copy.fields, copy.fieldValues, copy.mergedFrom) = (name, fields, fieldValues, mergedFrom)
        return copy
    }
}

extension Connector {
    func copy(id: String) -> Connector {
        var copy = Connector(id: id, from: from, to: to)
        (copy.name, copy.points, copy.routing, copy.stroke) = (name, points, routing, stroke)
        (copy.startArrow, copy.endArrow, copy.jumps, copy.label, copy.extra) = (startArrow, endArrow, jumps, label, extra)
        return copy
    }
}

/// Objects on the clipboard, as the contents of a small drawing file. So they can also be pasted into a text, or come from one.
public enum Clipboard {
    public static func text(for objects: [DrawingObject]) -> String {
        // Layers belong to the page, which does not come along.
        let objects = objects.map { object in
            var object = object
            object.layer = nil
            return object
        }
        return String(decoding: DrawingWriter.write(Drawing(pages: [Page(id: "clipboard", objects: objects)])), as: UTF8.self)
    }

    /// Nil if the text is not a drawing.
    public static func objects(in text: String) -> [DrawingObject]? {
        DrawingReader.read(Array(text.utf8)).drawing?.pages.first?.objects
    }
}
