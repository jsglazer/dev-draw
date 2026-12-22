import Foundation

/// The only ways to change a drawing. Every change goes through these, including text edits and versions loaded from disk, so undo covers all of it.
public enum EditCommand: Equatable, Sendable {
    /// Adds an object to a page. Index 0 is the back.
    case insert(DrawingObject, page: String, index: Int)
    case remove(id: String)
    /// Replaces the object that has the same ID.
    case update(DrawingObject)
    /// Puts the objects of a page in another order, from back to front. The list must hold every object of the page once.
    case reorder(page: String, ids: [String])
    /// Gives a page a size, or makes it an infinite canvas.
    case setPaper(Paper?, page: String)
    /// Replaces the layers of a page. Objects that name a layer which is gone are on the lowest one.
    case setLayers([DrawingLayer], page: String)
    /// Replaces the links to data files and their stored values.
    case setData([DataLink])
    /// Replaces the whole drawing, when it was loaded from disk.
    case load(Drawing)
}

/// Why a command was refused. A refused command changes nothing.
public enum EditError: Error, Equatable, Sendable {
    case unknownObject(String)
    case unknownPage(String)
    case duplicateID(String)
    /// The connector would be attached to something that is not a shape on its page.
    case missingShape(String, connector: String)
    /// A connector is still attached to the shape.
    case shapeInUse(String, connector: String)
    /// A number is not finite or is outside the limits of the file format.
    case valueOutOfRange(String)
    /// A new order does not hold every object of the page once.
    case incompleteOrder(page: String)
    /// Two layers have the same ID, or one has none.
    case invalidLayers(page: String)
    /// Two linked files have the same alias, or a name cannot be used.
    case invalidData(alias: String)
    case label(LabelError)
}

extension Drawing {
    /// Carries out a command and returns the one that undoes it.
    mutating func apply(_ command: EditCommand) throws(EditError) -> EditCommand {
        switch command {
        case let .insert(object, pageID, index):
            return try insert(object, pageID, index)

        case let .remove(id):
            let (page, index) = try position(of: id)
            for case let .connector(connector) in pages[page].objects where connector.targets.contains(id) {
                throw .shapeInUse(id, connector: connector.id)
            }
            let removed = pages[page].objects.remove(at: index)
            return .insert(removed, page: pages[page].id, index: index)

        case let .update(object):
            let (page, index) = try position(of: object.id)
            let old = pages[page].objects[index]
            guard old.isConnector == object.isConnector else { throw .unknownObject(object.id) }
            pages[page].objects[index] = try object.validated(on: pages[page])
            return .update(old)

        case let .reorder(pageID, ids):
            return try reorder(pageID, ids)

        case let .setPaper(paper, pageID):
            return try set(paper, pageID)

        case let .setLayers(layers, pageID):
            return try set(layers, pageID)

        case let .setData(links):
            return try set(links)

        case let .load(drawing):
            defer { self = drawing }
            return .load(self)
        }
    }

    private mutating func insert(_ object: DrawingObject, _ pageID: String, _ index: Int) throws(EditError) -> EditCommand {
        guard let page = pages.firstIndex(where: { $0.id == pageID }) else { throw .unknownPage(pageID) }
        guard !pages.contains(where: { $0.id == object.id }), self.object(object.id) == nil else { throw .duplicateID(object.id) }
        let object = try object.validated(on: pages[page])
        pages[page].objects.insert(object, at: min(max(index, 0), pages[page].objects.count))
        return .remove(id: object.id)
    }

    private mutating func set(_ paper: Paper?, _ pageID: String) throws(EditError) -> EditCommand {
        guard let page = pages.firstIndex(where: { $0.id == pageID }) else { throw .unknownPage(pageID) }
        let old = pages[page].paper
        var new = paper
        if let paper {
            // As it will be in the file.
            new = Paper(width: Precision.round(paper.width), height: Precision.round(paper.height))
            guard Paper.sizes.contains(paper.width), Paper.sizes.contains(paper.height) else { throw .valueOutOfRange(pageID) }
        }
        pages[page].paper = new
        return .setPaper(old, page: pageID)
    }

    private mutating func set(_ layers: [DrawingLayer], _ pageID: String) throws(EditError) -> EditCommand {
        guard let page = pages.firstIndex(where: { $0.id == pageID }) else { throw .unknownPage(pageID) }
        guard Set(layers.map(\.id)).count == layers.count, layers.allSatisfy({ !$0.id.isEmpty }) else { throw .invalidLayers(page: pageID) }
        defer { pages[page].layers = layers }
        return .setLayers(pages[page].layers, page: pageID)
    }

    private mutating func set(_ links: [DataLink]) throws(EditError) -> EditCommand {
        for (index, link) in links.enumerated() {
            let names = link.queries.map(\.name) + link.values.keys
            guard links[..<index].problem(withNewAlias: link.alias) == nil, names.allSatisfy(DataNames.isPath) else {
                throw .invalidData(alias: link.alias)
            }
        }
        defer { data = links }
        return .setData(data)
    }

    private mutating func reorder(_ pageID: String, _ ids: [String]) throws(EditError) -> EditCommand {
        guard let page = pages.firstIndex(where: { $0.id == pageID }) else { throw .unknownPage(pageID) }
        let old = pages[page].objects
        let byID = Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0) })
        let new = ids.compactMap { byID[$0] }
        guard new.count == old.count, ids.count == old.count, Set(ids).count == old.count else { throw .incompleteOrder(page: pageID) }
        pages[page].objects = new
        return .reorder(page: pageID, ids: old.map(\.id))
    }

    private func position(of id: String) throws(EditError) -> (page: Int, index: Int) {
        for (page, content) in pages.enumerated() {
            if let index = content.objects.firstIndex(where: { $0.id == id }) { return (page, index) }
        }
        throw .unknownObject(id)
    }
}

// MARK: Checks

/// Objects are rounded and checked here, so the drawing in memory is always exactly what its file would say.
private extension DrawingObject {
    /// Connectors in a merged shape come from the page, so they have been checked.
    func validatedPart(on page: Page) throws(EditError) -> DrawingObject {
        if case .shape = self { try validated(on: page) } else { self }
    }

    func validated(on page: Page) throws(EditError) -> DrawingObject {
        switch self {
        case var .shape(shape):
            shape.name = try check(name: shape.name)
            shape.x = try check(shape.x, in: DrawingLimits.coordinate)
            shape.y = try check(shape.y, in: DrawingLimits.coordinate)
            shape.width = try check(shape.width, in: DrawingLimits.size)
            shape.height = try check(shape.height, in: DrawingLimits.size)
            shape.rotation = try check(shape.rotation, in: DrawingLimits.rotation)
            shape.radius = try check(shape.radius, in: DrawingLimits.distance)
            shape.padding = try check(shape.padding, in: DrawingLimits.distance)
            guard shape.kind == .path ? 2 ... DrawingLimits.maxPoints ~= shape.points.count : shape.points.isEmpty,
                  (shape.kind == .image) == (shape.image != nil) else { throw .valueOutOfRange(id) }
            for index in shape.points.indices { shape.points[index] = try check(shape.points[index], in: DrawingLimits.fraction, digits: Precision.fractions) }
            shape.stroke.width = try check(shape.stroke.width, in: DrawingLimits.strokeWidth)
            shape.fill = shape.fill?.roundedToBytes
            shape.stroke.color = shape.stroke.color?.roundedToBytes
            shape.label = try check(shape.label)
            guard shape.fields.count <= DrawingLimits.maxFields, shape.fields.isEmpty || shape.kind == .image else { throw .valueOutOfRange(id) }
            shape.fields = shape.fields.map(\.rounded)
            shape.mergedFrom = try shape.mergedFrom.map { part throws(EditError) in try part.validatedPart(on: page) }
            return .shape(shape)
        case var .connector(connector):
            let shapes = page.shapeIDs
            for target in connector.targets where !shapes.contains(target) { throw .missingShape(target, connector: id) }
            connector.name = try check(name: connector.name)
            connector.from.place = try check(connector.from.place)
            connector.to.place = try check(connector.to.place)
            guard connector.points.count <= DrawingLimits.maxPoints else { throw .valueOutOfRange(id) }
            for index in connector.points.indices { connector.points[index] = try check(connector.points[index], in: DrawingLimits.coordinate) }
            connector.stroke.width = try check(connector.stroke.width, in: DrawingLimits.strokeWidth)
            connector.stroke.color = connector.stroke.color?.roundedToBytes
            connector.label = try check(connector.label)
            return .connector(connector)
        }
    }

    func check(_ value: Double, in range: ClosedRange<Double>, digits: Int = Precision.points) throws(EditError) -> Double {
        // The range comes first: rounding is only safe for values that are finite and not huge.
        guard value.isFinite, abs(value) <= 1_000_000 else { throw .valueOutOfRange(id) }
        let rounded = Precision.round(value, digits)
        guard range.contains(rounded) else { throw .valueOutOfRange(id) }
        return rounded
    }

    func check(_ point: DrawingPoint, in range: ClosedRange<Double>, digits: Int = Precision.points) throws(EditError) -> DrawingPoint {
        try DrawingPoint(x: check(point.x, in: range, digits: digits), y: check(point.y, in: range, digits: digits))
    }

    func check(_ place: ConnectorEnd.Place) throws(EditError) -> ConnectorEnd.Place {
        switch place {
        case .nearestSide: place
        case let .fixed(shape, at): try .fixed(on: shape, at: check(at, in: DrawingLimits.fraction, digits: Precision.fractions))
        case let .free(point): try .free(check(point, in: DrawingLimits.coordinate))
        }
    }

    /// One line, or nil if nothing is left of it.
    func check(name: String?) throws(EditError) -> String? {
        guard let name else { return nil }
        let clean = DataText.singleLine(name).trimmingCharacters(in: .whitespaces)
        guard clean.utf16.count <= DrawingLimits.maxName else { throw .valueOutOfRange(id) }
        return clean.isEmpty ? nil : clean
    }

    func check(_ label: ObjectLabel) throws(EditError) -> ObjectLabel {
        var label = label
        label.text = LabelSource.normalized(label.text)
        let length = label.text.utf16.count
        guard length <= LabelLimits.maxLabelLength else { throw .label(.tooLong(length: length, limit: LabelLimits.maxLabelLength)) }
        label.style.size = try check(label.style.size, in: DrawingLimits.fontSize)
        label.style.color = label.style.color.roundedToBytes
        return label
    }
}

private extension ImageField {
    var rounded: ImageField {
        ImageField(text: DataText.singleLine(text), place: place, size: size, alignment: alignment, color: color.roundedToBytes, isBold: isBold)
    }
}

private extension RGBA {
    var roundedToBytes: RGBA {
        func round(_ component: Double) -> Double { (min(1, max(0, component)) * 255).rounded() / 255 }
        return RGBA(red: round(red), green: round(green), blue: round(blue), alpha: round(alpha))
    }
}

private extension DrawingObject {
    var isConnector: Bool { if case .connector = self { true } else { false } }
}
