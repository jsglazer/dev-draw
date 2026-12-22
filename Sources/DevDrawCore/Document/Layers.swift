/// A layer of a page. The objects of a layer are in front of everything on the layers below it.
public struct DrawingLayer: Equatable, Sendable, Identifiable {
    public let id: String
    public var name: String
    /// Not shown on the canvas, where its objects cannot be selected either.
    public var isHidden = false
    /// Its objects are shown but cannot be selected or changed on the canvas.
    public var isLocked = false
    /// Whether prints and exports contain it, no matter whether it is hidden on the canvas.
    public var isPrinted = true
    var extra: [JSONMember] = []

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    /// Whether objects on it can be selected, changed and added.
    public var isEditable: Bool { !isHidden && !isLocked }

    /// What a page without layers of its own has.
    static let standard = DrawingLayer(id: "layer-1", name: "Layer 1")
}

/// Which objects are on which layer.
///
/// `objects` holds the order within each layer. An object that names no layer, or one that does not exist, is on the lowest.
public extension Page {
    /// From back to front. There is always at least one.
    var allLayers: [DrawingLayer] { layers.isEmpty ? [.standard] : layers }

    func layer(of object: DrawingObject) -> DrawingLayer { Self.layer(of: object, in: allLayers) }

    private static func layer(of object: DrawingObject, in layers: [DrawingLayer]) -> DrawingLayer {
        layers.first { $0.id == object.layer } ?? layers[0]
    }

    /// All objects from back to front, with the layers taken into account.
    var stacked: [DrawingObject] { stacked(objects) }

    internal func stacked(_ objects: [DrawingObject]) -> [DrawingObject] {
        let layers = allLayers
        guard layers.count > 1 else { return objects }
        let byLayer = Dictionary(grouping: objects) { Self.layer(of: $0, in: layers).id }
        return layers.flatMap { byLayer[$0.id] ?? [] }
    }

    private func stacked(where isIncluded: (DrawingLayer) -> Bool) -> [DrawingObject] {
        if layers.allSatisfy(isIncluded) { return stacked }
        let ids = Set(allLayers.filter(isIncluded).map(\.id))
        return stacked.filter { ids.contains(layer(of: $0).id) }
    }

    /// What the canvas shows, from back to front.
    var visible: [DrawingObject] { stacked { !$0.isHidden } }
    /// What can be selected and changed on the canvas, from back to front.
    var editable: [DrawingObject] { stacked(where: \.isEditable) }
    /// What prints and exports contain, from back to front.
    var printed: [DrawingObject] { stacked(where: \.isPrinted) }

    func objects(onLayers ids: Set<String>) -> [DrawingObject] { objects.filter { ids.contains(layer(of: $0).id) } }

    // MARK: Changing layers

    /// Gives the page other layers. Every object stays on the layer it is on, also if that was only implied by its being the lowest.
    /// - Parameters:
    ///   - gone: objects that are removed at the same time.
    ///   - target: where the objects of a layer go, for a layer that is not there any more.
    private func changingLayers(to new: [DrawingLayer], without gone: Set<String> = [], _ target: (String) -> String = { $0 }) -> [EditCommand] {
        let ids = Set(new.map(\.id))
        let moved = objects.compactMap { object -> EditCommand? in
            guard !gone.contains(object.id) else { return nil }
            let id = target(layer(of: object).id)
            let isNamed = object.layer.map(ids.contains) ?? true
            if isNamed, Self.layer(of: object, in: new).id == id { return nil }
            var object = object
            object.layer = id
            return .update(object)
        }
        return moved + [.setLayers(new, page: id)]
    }

    /// Adds an empty layer in front of another one, or in front of all.
    func addingLayer(above other: String?) -> (commands: [EditCommand], id: String) {
        var layers = allLayers
        var ids = FreshNames(layers.map(\.id) + objects.compactMap(\.layer)), names = Set(layers.map(\.name))
        let id = ids.take("layer")
        var number = layers.count + 1
        while !names.insert("Layer \(number)").inserted { number += 1 }
        let index = layers.firstIndex { $0.id == other }.map { $0 + 1 } ?? layers.count
        layers.insert(DrawingLayer(id: id, name: "Layer \(number)"), at: index)
        return (changingLayers(to: layers), id)
    }

    /// Changes the name or the switches of layers.
    func changingLayers(_ ids: Set<String>, _ change: (inout DrawingLayer) -> Void) -> [EditCommand] {
        let old = allLayers
        let new = old.map { layer in
            var layer = layer
            if ids.contains(layer.id) { change(&layer) }
            return layer
        }
        return new == old ? [] : changingLayers(to: new)
    }

    /// Moves a layer one place to the front, or to the back.
    func movingLayer(_ id: String, forward: Bool) -> [EditCommand] {
        var layers = allLayers
        guard let index = layers.firstIndex(where: { $0.id == id }), layers.indices.contains(index + (forward ? 1 : -1)) else { return [] }
        layers.swapAt(index, index + (forward ? 1 : -1))
        return changingLayers(to: layers)
    }

    /// Moves layers to another place in the order. They keep their own order, also if they were not next to each other.
    /// - Parameter index: they go before the layer that has this place in `allLayers` now. 0 is the back, and the number of layers the front.
    func movingLayers(_ ids: Set<String>, to index: Int) -> [EditCommand] {
        let old = allLayers, moved = old.filter { ids.contains($0.id) }
        let index = min(max(index, 0), old.count)
        let new = old[..<index].filter { !ids.contains($0.id) } + moved + old[index...].filter { !ids.contains($0.id) }
        return new.map(\.id) == old.map(\.id) ? [] : changingLayers(to: Array(new))
    }

    /// Whether layers can go: one has to stay, and a locked one is protected.
    func canRemoveLayers(_ ids: Set<String>) -> Bool {
        let gone = allLayers.filter { ids.contains($0.id) }
        return !gone.isEmpty && gone.count < allLayers.count && !gone.contains(where: \.isLocked)
    }

    /// Removes layers with everything on them.
    func removingLayers(_ ids: Set<String>) -> [EditCommand] {
        guard canRemoveLayers(ids) else { return [] }
        let removal = removing(Set(objects(onLayers: ids).map(\.id)))
        let gone = Set(removal.compactMap { if case let .remove(id) = $0 { id } else { nil } })
        return removal + changingLayers(to: allLayers.filter { !ids.contains($0.id) }, without: gone)
    }

    func canMergeLayers(_ ids: Set<String>) -> Bool {
        let merged = allLayers.filter { ids.contains($0.id) }
        return merged.count > 1 && !merged.contains(where: \.isLocked)
    }

    /// Puts everything on several layers onto the foremost of them, in the same order from back to front.
    ///
    /// The result is shown if any of them was, and printed if any of them was, so nothing disappears.
    func mergingLayers(_ ids: Set<String>) -> [EditCommand] {
        let merged = allLayers.filter { ids.contains($0.id) }
        guard canMergeLayers(ids), var target = merged.last else { return [] }
        target.isHidden = merged.allSatisfy(\.isHidden)
        target.isPrinted = merged.contains(where: \.isPrinted)
        let new = allLayers.compactMap { $0.id == target.id ? target : ids.contains($0.id) ? nil : $0 }
        return ordering(stacked.map(\.id)) + changingLayers(to: new) { ids.contains($0) ? target.id : $0 }
    }

    /// Puts objects onto a layer, in front of what is there. Nothing can be put onto a locked layer.
    func moving(_ ids: Set<String>, toLayer layerID: String) -> [EditCommand] {
        guard let target = allLayers.first(where: { $0.id == layerID }), !target.isLocked else { return [] }
        let moved = stacked.filter { ids.contains($0.id) && layer(of: $0).id != layerID }.map(\.id)
        guard !moved.isEmpty else { return [] }
        let gone = Set(moved)
        return ordering(stacked.map(\.id).filter { !gone.contains($0) } + moved) + changing(gone) { $0.layer = layerID }
    }

    internal func ordering(_ ids: [String]) -> [EditCommand] { ids == objects.map(\.id) ? [] : [.reorder(page: id, ids: ids)] }
}
