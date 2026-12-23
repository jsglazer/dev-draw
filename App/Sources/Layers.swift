import DevDrawCore
import Foundation

/// Where the list of layers is shown.
enum LayersPlace: Hashable { case hidden, sidebar, floating }

/// What the list of layers does.
extension DocumentModel {
    /// The layer that new objects go to. The foremost one until another is picked.
    var activeLayer: DrawingLayer {
        let layers = page.allLayers
        return layers.first { $0.id == activeLayerID } ?? layers[layers.count - 1]
    }

    /// The layers that are picked in the list. The active one always is.
    var selectedLayers: Set<String> { pickedLayers.intersection(page.allLayers.map(\.id)).union([activeLayer.id]) }

    /// - Parameters:
    ///   - adds: adds the layer to the others that are picked, or takes it away.
    ///   - extends: picks everything from the active layer to this one.
    func pickLayer(_ id: String, adds: Bool = false, extends: Bool = false) {
        let layers = page.allLayers.map(\.id)
        if extends, let from = layers.firstIndex(of: activeLayer.id), let to = layers.firstIndex(of: id) {
            pickedLayers = Set(layers[min(from, to) ... max(from, to)])
        } else if adds, selectedLayers.contains(id) {
            let rest = selectedLayers.subtracting([id])
            guard let other = layers.last(where: rest.contains) else { return }
            pickedLayers = rest
            if activeLayer.id == id { activeLayerID = other }
        } else {
            pickedLayers = adds ? selectedLayers.union([id]) : [id]
            activeLayerID = id
        }
    }

    func addLayer() {
        let (commands, id) = page.addingLayer(above: activeLayer.id)
        change("New Layer", commands)
        pickLayer(id)
    }

    /// Makes a layer in front of the active one and moves the selection there, as one undo step.
    func moveSelectionToNewLayer(named name: String) {
        let (commands, id) = page.addingLayer(above: activeLayer.id), name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var all = commands
        func add(_ next: (Page) -> [EditCommand]) { if let page = session.drawing.applying(all).pages.first { all += next(page) } }
        if !name.isEmpty { add { $0.changingLayers([id]) { $0.name = name } } }
        add { $0.moving(selection, toLayer: id) }
        change("Move to New Layer", all, on: selection)
        remember("Move to New Layer", on: selection)
        pickLayer(id)
    }

    /// The name that a new layer would get by itself.
    var nextLayerName: String {
        let (commands, id) = page.addingLayer(above: nil)
        return session.drawing.applying(commands).pages.first?.allLayers.first { $0.id == id }?.name ?? ""
    }

    /// The layers with anything that is selected.
    var layersOfSelection: Set<String> { Set(page.objects.filter { selection.contains($0.id) }.map { page.layer(of: $0).id }) }

    /// An empty name changes nothing.
    func renameLayer(_ id: String, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        change("Rename Layer", page.changingLayers([id]) { $0.name = name })
    }

    func toggleLayer(_ layer: DrawingLayer, _ part: WritableKeyPath<DrawingLayer, Bool>) {
        let name = switch part {
        case \.isHidden: layer.isHidden ? "Show Layer" : "Hide Layer"
        case \.isLocked: layer.isLocked ? "Unlock Layer" : "Lock Layer"
        default: layer.isPrinted ? "Do Not Print Layer" : "Print Layer"
        }
        change(name, page.changingLayers([layer.id]) { $0[keyPath: part].toggle() })
    }

    func moveLayer(forward: Bool) { change(forward ? "Move Layer Up" : "Move Layer Down", page.movingLayer(activeLayer.id, forward: forward)) }

    /// Moves a layer that was dragged in the list, with the others if several are picked and it is one of them.
    /// - Parameter place: the row that it goes above. The list has the foremost layer first.
    func moveLayer(_ id: String, above place: Int) {
        let ids = selectedLayers.contains(id) ? selectedLayers : [id]
        change(ids.count == 1 ? "Reorder Layer" : "Reorder Layers", page.movingLayers(ids, to: page.allLayers.count - place))
    }

    func mergeLayers() {
        let merged = page.allLayers.last { selectedLayers.contains($0.id) }?.id
        change("Merge Layers", page.mergingLayers(selectedLayers))
        if let merged { pickLayer(merged) }
    }

    func deleteLayers() {
        let gone = selectedLayers, layers = page.allLayers
        let first = layers.firstIndex { gone.contains($0.id) } ?? 0
        let next = layers[..<first].last ?? layers.first { !gone.contains($0.id) }
        change("Delete Layer", page.removingLayers(gone))
        if let next { pickLayer(next.id) }
    }

    /// - Parameter ids: the objects it is about, if it is not only about layers.
    private func change(_ name: String, _ commands: [EditCommand], on ids: Set<DrawingObject.ID> = []) {
        guard !commands.isEmpty else { return }
        // What is being written or drawn belongs to the layers as they are now.
        endEditing()
        finishPolygon()
        perform(commands)
        note(described(name, on: ids))
    }

    /// Says why nothing can be added to the active layer, if that is so.
    func explainBlockedLayer() -> Bool {
        let layer = activeLayer
        guard !layer.isEditable else { return false }
        note("“\(layer.name)” is \(layer.isHidden ? "hidden" : "locked"). Pick another layer to draw on.")
        return true
    }

    func toggleLayersPanel() {
        if layersPlace == .floating || (layersPlace == .sidebar && showsInspector) {
            layersPlace = .hidden
        } else {
            layersPlace = .sidebar
            showsInspector = true
        }
    }

    /// Moves the list out of the sidebar into a window of its own, or back.
    func toggleLayersWindow() {
        layersPlace = layersPlace == .floating ? .sidebar : .floating
        if layersPlace == .sidebar { showsInspector = true }
    }
}
