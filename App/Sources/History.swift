import DevDrawCore
import Foundation

/// The latest commands, the last one at the end.
struct CommandHistory: Equatable {
    struct Entry: Identifiable, Equatable {
        let id: Int
        let text: String
    }

    private static let limit = 500
    private(set) var entries: [Entry] = []

    mutating func add(_ command: String) {
        entries.append(Entry(id: (entries.last?.id ?? 0) + 1, text: command))
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
    }
}

/// What the status bar and its history are told.
extension DocumentModel {
    var lastCommand: String { history.entries.last?.text ?? "" }

    /// Shows a command in the status bar.
    func note(_ command: String) { if command != lastCommand { history.add(command) } }

    /// Shows a command with the objects it was for, such as "Resize Router 1", and remembers it as the last thing done to them.
    func note(_ command: String, on ids: Set<DrawingObject.ID>) {
        note(described(command, on: ids))
        remember(command, on: ids)
    }

    func described(_ command: String, on ids: Set<DrawingObject.ID>) -> String {
        let objects = page.objects.filter { ids.contains($0.id) }
        guard let first = objects.first else { return command }
        let what = objects.count == 1 ? first.title : "\(objects.count) objects"
        return command + (command.contains(" ") ? ": " : " ") + what
    }

    /// Remembers the last thing done to objects, which the status bar shows when one of them is selected.
    func remember(_ action: String, on ids: Set<DrawingObject.ID>) { for id in ids { lastActions[id] = action } }

    /// Remembers what changed something, for changes that can be anywhere in the drawing.
    func remember(_ action: String, since old: Drawing) {
        let before = Dictionary(old.pages.flatMap(\.objects).map { ($0.id, $0) }) { first, _ in first }
        remember(action, on: Set(session.drawing.pages.flatMap(\.objects).filter { before[$0.id] != $0 }.map(\.id)))
    }

    /// - Parameter isExplicit: the user asked for it. A save that happens by itself is only worth a line if it fails.
    func noteSave(isExplicit: Bool, error: (any Error)? = nil) {
        if let error {
            if (error as? CocoaError)?.code != .userCancelled { note("Not saved: \(error.localizedDescription)") }
        } else if isExplicit {
            // With the time, so that each save is a line of its own.
            note("Save “\(host?.drawingName ?? "Drawing")” (\(now().formatted(date: .omitted, time: .standard)))")
        }
    }

    /// Gives an object a name of its own. An empty one takes the name away.
    func rename(_ id: DrawingObject.ID, to name: String) {
        guard var object = session.drawing.object(id) else { return }
        let old = object
        object.name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : name
        guard object.name != old.name else { return }
        perform([.update(object)])
        guard let new = session.drawing.object(id), new.name != old.name else { return }
        note(new.name.map { "Rename \(old.title) to “\($0)”" } ?? "Remove Name: \(old.title)")
        remember("Rename", on: [id])
    }
}

extension DrawingObject {
    /// Its own name, or else what kind of object it is.
    var title: String { name ?? kindName }

    var kindName: String {
        switch self {
        case let .connector(connector): connector.startArrow == .none && connector.endArrow == .none ? "Line" : "Arrow"
        case let .shape(shape):
            switch shape.kind {
            case .path: shape.mergedFrom.isEmpty ? (shape.isClosed ? "Polygon" : "Path") : "Merged Shape"
            case .rectangle where shape.radius > 0: "Rounded Rectangle"
            default: shape.kind.rawValue.capitalized
            }
        }
    }
}

/// What the status bar says about the selection.
struct SelectionInfo: Equatable {
    let type: String
    let layer: String
    /// Only for a single object.
    private(set) var id: String?
    /// The object's own name, if it has one.
    private(set) var name: String?
    /// The last thing done to it since the drawing was opened.
    private(set) var action: String?

    /// Such as "Router 1 (Rectangle): Resize".
    var title: String { (name.map { "\($0) (\(type))" } ?? type) + (action.map { ": \($0)" } ?? "") }

    @MainActor
    init(_ model: DocumentModel) {
        let page = model.page, objects = page.objects.filter { model.selection.contains($0.id) }
        guard !objects.isEmpty else {
            (type, layer) = ("Nothing selected", "Layer: \(model.activeLayer.name)")
            return
        }
        let used = model.layersOfSelection, layers = page.allLayers.reversed().filter { used.contains($0.id) }.map(\.name)
        layer = (layers.count == 1 ? "Layer: " : "Layers: ") + layers.joined(separator: ", ")
        if objects.count == 1 {
            type = objects[0].kindName
            (id, name, action) = (objects[0].id, objects[0].name, model.lastActions[objects[0].id])
        } else {
            let kinds = Dictionary(grouping: objects.map(\.kindName)) { $0 }.map { (name: $0.key, count: $0.value.count) }
                .sorted { ($1.count, $0.name) < ($0.count, $1.name) }
            type = "\(objects.count) objects: " + kinds.map { "\($0.count) × \($0.name)" }.joined(separator: ", ")
        }
    }
}
