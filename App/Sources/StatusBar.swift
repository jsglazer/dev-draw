import DevDrawCore
import DevStyleKit
import SwiftUI

/// The strip at the bottom of the window. Left are the commands so far, and right what is selected and the version of the app.
struct StatusBar: View {
    @Environment(\.dsTheme) private var theme
    let model: DocumentModel

    static let version = "DevDraw " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
    /// Twice the height of the single line it used to be.
    private static let height: CGFloat = 50

    var body: some View {
        HStack(spacing: 0) {
            commands.frame(maxWidth: .infinity)
            theme.color("border").frame(width: 1)
            details.frame(maxWidth: .infinity)
        }
        .font(.callout)
        .foregroundStyle(theme.color("muted"))
        .frame(height: Self.height)
        .background(theme.color("panel"))
        .overlay(alignment: .top) { theme.color("border").frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("status-bar")
    }

    private var commands: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    if model.history.entries.isEmpty { Text("Ready") }
                    ForEach(model.history.entries) { entry in
                        let isLast = entry.id == model.history.entries.last?.id
                        Text(entry.text).foregroundStyle(theme.color(isLast ? "fg" : "muted")).id(entry.id)
                            .accessibilityIdentifier(isLast ? "last-command" : "earlier-command")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: model.history.entries.last?.id) { _, last in if let last { reader.scrollTo(last, anchor: .bottom) } }
        }
        .help("The commands so far. Scroll to see earlier ones.")
        .accessibilityIdentifier("command-history")
    }

    private var details: some View {
        let info = SelectionInfo(model)
        return VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 16) {
                Text(info.type).foregroundStyle(theme.color("fg")).help("What is selected").accessibilityIdentifier("object-type")
                Spacer(minLength: 0)
                Text(Self.version).monospacedDigit().help("Version").accessibilityIdentifier("version")
            }
            HStack(spacing: 16) {
                Text(info.layer).help(model.selection.isEmpty ? "New objects go to this layer" : "Where the selection is")
                    .accessibilityIdentifier("object-layer")
                if let id = info.id {
                    Text("ID: \(id)").textSelection(.enabled).truncationMode(.middle).help("The object's ID in the file")
                        .accessibilityIdentifier("object-id")
                }
                Spacer(minLength: 0)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }
}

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

/// What the status bar says about the selection.
struct SelectionInfo: Equatable {
    let type: String
    let layer: String
    /// Only for a single object.
    let id: String?

    @MainActor
    init(_ model: DocumentModel) {
        let page = model.page, objects = page.objects.filter { model.selection.contains($0.id) }
        guard !objects.isEmpty else {
            (type, layer, id) = ("Nothing selected", "Layer: \(model.activeLayer.name)", nil)
            return
        }
        let names = objects.map(Self.name)
        if objects.count == 1 { type = names[0] } else {
            let kinds = Dictionary(grouping: names) { $0 }.map { (name: $0.key, count: $0.value.count) }.sorted { ($1.count, $0.name) < ($0.count, $1.name) }
            type = "\(objects.count) objects: " + kinds.map { "\($0.count) × \($0.name)" }.joined(separator: ", ")
        }
        let used = model.layersOfSelection, layers = page.allLayers.reversed().filter { used.contains($0.id) }.map(\.name)
        layer = (layers.count == 1 ? "Layer: " : "Layers: ") + layers.joined(separator: ", ")
        id = objects.count == 1 ? objects[0].id : nil
    }

    private static func name(_ object: DrawingObject) -> String {
        switch object {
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
