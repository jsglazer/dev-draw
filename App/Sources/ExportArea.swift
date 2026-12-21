import DevDrawCore
import DevDrawRender
import DevStyleKit
import SwiftUI

/// The choices for how much of the page is exported or printed.
enum AreaChoice: String, CaseIterable {
    case extents, selection, screen, page

    var title: String { rawValue.capitalized }

    @MainActor
    static func available(in model: DocumentModel) -> [AreaChoice] {
        allCases.filter { choice in
            switch choice {
            case .extents: true
            case .selection: !model.selection.isEmpty
            case .screen: model.visibleRect() != nil
            case .page: model.page.paper != nil
            }
        }
    }

    /// The area that was chosen last may not exist now. Then everything is shown.
    @MainActor
    func area(in model: DocumentModel) -> ExportArea {
        switch self {
        case .selection where !model.selection.isEmpty: .selection(model.selection)
        case .screen: model.visibleRect().map(ExportArea.rectangle) ?? .extents
        case .page where model.page.paper != nil: .page
        default: .extents
        }
    }
}

/// Chooses the area, and says what is special about it.
struct AreaRows: View {
    @Environment(\.dsTheme) private var theme
    let model: DocumentModel
    @Binding var choice: AreaChoice

    var body: some View {
        let available = AreaChoice.available(in: model), shown = available.contains(choice) ? choice : .extents
        Picker("Area", selection: Binding { shown } set: { choice = $0 }) { ForEach(available, id: \.self) { Text($0.title).tag($0) } }
            .pickerStyle(.segmented)
        ForEach(notes(shown), id: \.self) { Text($0).font(.callout).foregroundStyle(theme.color("muted")) }
    }

    private func notes(_ shown: AreaChoice) -> [String] {
        let meaning = switch shown {
        case .extents: "The whole drawing, cut to its edges."
        case .selection: "Only what is selected."
        case .screen: "The part of the page that is on screen now."
        case .page: "The whole paper."
        }
        var notes = [meaning]
        let missing = [
            model.selection.isEmpty ? "select objects first to get Selection" : nil,
            model.page.paper == nil ? "give the page a size to get Page" : nil,
        ]
        let hint = missing.compactMap(\.self).joined(separator: ", and ")
        if !hint.isEmpty { notes.append(hint.prefix(1).uppercased() + hint.dropFirst() + ".") }
        let page = model.page
        let hidden = page.allLayers.filter { $0.isHidden && $0.isPrinted && !page.objects(onLayers: [$0.id]).isEmpty }.map { "“\($0.name)”" }
        if shown != .selection, !hidden.isEmpty {
            notes
                .append(
                    "Hidden layers that are set to print are included: \(hidden.joined(separator: ", ")). The printer button in the layers panel changes that.",
                )
        }
        return notes
    }
}
