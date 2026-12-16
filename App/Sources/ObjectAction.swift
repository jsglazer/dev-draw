import DevDrawCore
import Foundation

#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

/// Everything that can be done with the selected objects from a menu. The Mac's menu bar, its context menu and the menu in the tool strip all use this
/// list.
enum ObjectAction: Hashable {
    case copy, cut, paste, duplicate, delete, selectAll
    case copyFormat, pasteFormat
    case group, ungroup
    case layer(Page.Layer)
    case align(Page.Alignment)
    case distributeHorizontally, distributeVertically

    static let editing: [ObjectAction] = [.cut, .copy, .paste, .duplicate, .delete, .selectAll]
    static let format: [ObjectAction] = [.copyFormat, .pasteFormat]
    static let grouping: [ObjectAction] = [.group, .ungroup]
    static let order: [ObjectAction] = Page.Layer.allCases.map(ObjectAction.layer)
    static let alignment: [ObjectAction] = Page.Alignment.allCases.map(ObjectAction.align) + [.distributeHorizontally, .distributeVertically]

    var title: String {
        switch self {
        case .copy: "Copy"
        case .cut: "Cut"
        case .paste: "Paste"
        case .duplicate: "Duplicate Selection"
        case .delete: "Delete"
        case .selectAll: "Select All"
        case .copyFormat: "Copy Format"
        case .pasteFormat: "Paste Format"
        case .group: "Group"
        case .ungroup: "Ungroup"
        case .layer(.front): "Bring to Front"
        case .layer(.forward): "Bring Forward"
        case .layer(.backward): "Send Backward"
        case .layer(.back): "Send to Back"
        case .align(.left): "Align Left"
        case .align(.center): "Align Centres"
        case .align(.right): "Align Right"
        case .align(.top): "Align Top"
        case .align(.middle): "Align Middles"
        case .align(.bottom): "Align Bottom"
        case .distributeHorizontally: "Distribute Horizontally"
        case .distributeVertically: "Distribute Vertically"
        }
    }

    var symbol: String {
        switch self {
        case .copy: "doc.on.doc"
        case .cut: "scissors"
        case .paste: "doc.on.clipboard"
        case .duplicate: "plus.square.on.square"
        case .delete: "trash"
        case .selectAll: "checkmark.rectangle.stack"
        case .copyFormat: "paintbrush"
        case .pasteFormat: "paintbrush.fill"
        case .group: "square.on.square.squareshape.controlhandles"
        case .ungroup: "squareshape.split.2x2"
        case .layer(.front): "square.3.layers.3d.top.filled"
        case .layer(.forward): "square.2.layers.3d.top.filled"
        case .layer(.backward): "square.2.layers.3d.bottom.filled"
        case .layer(.back): "square.3.layers.3d.bottom.filled"
        case .align(.left): "align.horizontal.left"
        case .align(.center): "align.horizontal.center"
        case .align(.right): "align.horizontal.right"
        case .align(.top): "align.vertical.top"
        case .align(.middle): "align.vertical.center"
        case .align(.bottom): "align.vertical.bottom"
        case .distributeHorizontally: "distribute.horizontal.center"
        case .distributeVertically: "distribute.vertical.center"
        }
    }
}

/// The clipboard of the system. It holds plain text: either a small drawing or anything else.
@MainActor
enum SystemClipboard {
    static var text: String? {
        get {
            #if os(macOS)
                NSPasteboard.general.string(forType: .string)
            #else
                UIPasteboard.general.string
            #endif
        }
        set {
            #if os(macOS)
                NSPasteboard.general.clearContents()
                if let newValue { NSPasteboard.general.setString(newValue, forType: .string) }
            #else
                UIPasteboard.general.string = newValue
            #endif
        }
    }

    /// Reading the text itself would make iOS ask for permission.
    static var hasText: Bool {
        #if os(macOS)
            NSPasteboard.general.availableType(from: [.string]) != nil
        #else
            UIPasteboard.general.hasStrings
        #endif
    }
}

extension DocumentModel {
    func canPerform(_ action: ObjectAction) -> Bool {
        switch action {
        case .copy, .cut, .duplicate, .delete, .layer, .copyFormat: !selection.isEmpty
        case .pasteFormat: !selection.isEmpty && preferences.copiedFormat != nil
        case .paste: SystemClipboard.hasText
        case .selectAll: !page.objects.isEmpty
        case .group: selection.count > 1
        case .ungroup: page.objects.contains { selection.contains($0.id) && $0.group != nil }
        case .align: page.unitCount(selection) > 1
        case .distributeHorizontally, .distributeVertically: page.unitCount(selection) > 2
        }
    }

    func perform(_ action: ObjectAction) {
        endEditing()
        switch action {
        case .copy: copySelection()
        case .cut:
            copySelection()
            perform(page.removing(selection))
        case .paste: SystemClipboard.text.map(paste)
        case .duplicate: add(page.copies(of: selection), x: 20, y: 20)
        case .delete: perform(page.removing(selection))
        case .selectAll:
            tool = .select
            select(Set(page.objects.map(\.id)))
        case .copyFormat: preferences.copiedFormat = page.objects.last { selection.contains($0.id) }.map(ObjectFormat.init)
        case .pasteFormat: if let format = preferences.copiedFormat { perform(page.changing(selection, format.apply)) }
        default: perform(arranging(action))
        }
    }

    private func arranging(_ action: ObjectAction) -> [EditCommand] {
        switch action {
        case .group: page.grouping(selection)
        case .ungroup: page.ungrouping(selection)
        case let .layer(layer): page.moving(selection, to: layer)
        case let .align(alignment): page.aligning(selection, alignment)
        case .distributeHorizontally: page.distributing(selection, .horizontal)
        case .distributeVertically: page.distributing(selection, .vertical)
        default: []
        }
    }

    func nudge(x: Double, y: Double) { perform(page.moving(selection, x: x, y: y), name: "nudge") }

    private func copySelection() {
        guard !selection.isEmpty else { return }
        SystemClipboard.text = Clipboard.text(for: page.copies(of: selection))
    }

    /// Pastes objects, or makes a text box of any other text.
    func paste(_ text: String) {
        if let objects = Clipboard.objects(in: text) {
            // Beside the original if that is still there, or else in its old place.
            let isHere = objects.contains { page.objects.contains($0) }
            return add(objects, x: isHere ? 20 : 0, y: isHere ? 20 : 0)
        }
        let clean = LabelSource.normalized(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.utf16.count <= LabelLimits.maxLabelLength else { return }
        var box = DrawingShape(id: "text", kind: .text, x: visibleCenter.x - 120, y: visibleCenter.y - 12, width: 240, height: 24)
        box.label.text = clean
        if let height = renderer.textHeight(of: box) { box.height = max(box.height, height.rounded(.up)) }
        add([.shape(box)], x: 0, y: 0)
    }

    private func add(_ objects: [DrawingObject], x: Double, y: Double) {
        let (commands, ids) = session.drawing.adding(objects, to: page, x: x, y: y)
        perform(commands)
        tool = .select
        select(ids.intersection(page.objects.map(\.id)))
    }
}
