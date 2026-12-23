import DevDrawCore
import DevDrawRender
import Foundation
import UniformTypeIdentifiers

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
    case merge, unmerge
    case exportSelection
    /// Puts a picture into the image library.
    case saveToLibrary
    case layer(Page.Layer)
    case moveToLayer(String)
    /// Asks for a name, makes the layer and moves the selection there.
    case moveToNewLayer
    case align(Page.Alignment)
    case distributeHorizontally, distributeVertically

    static let editing: [ObjectAction] = [.cut, .copy, .paste, .duplicate, .delete, .selectAll]
    static let format: [ObjectAction] = [.copyFormat, .pasteFormat]
    static let grouping: [ObjectAction] = [.group, .ungroup, .merge, .unmerge]
    static let output: [ObjectAction] = [.exportSelection, .saveToLibrary]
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
        case .merge: "Merge"
        case .unmerge: "Unmerge"
        case .exportSelection: "Export…"
        case .saveToLibrary: "Save to Image Library"
        case .moveToLayer: "Move to Layer"
        case .moveToNewLayer: "New Layer…"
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

    /// What the history calls it.
    var name: String { self == .duplicate ? "Duplicate" : title.replacing("…", with: "") }
    /// A dialog that is cancelled did nothing, and what was pasted has no name before, so these are noted at the end.
    fileprivate var speaksForItself: Bool { self == .exportSelection || self == .moveToNewLayer || self == .paste }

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
        case .merge: "square.on.square.dashed"
        case .unmerge: "square.dashed"
        case .exportSelection: "square.and.arrow.up"
        case .saveToLibrary: "photo.badge.plus"
        case .moveToLayer: "square.3.layers.3d"
        case .moveToNewLayer: "plus.square.on.square"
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

/// The clipboard of the system. DevDraw puts a small drawing on it as plain text, and takes text, pictures and picture files from it.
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

    /// Picture files that were copied in Finder.
    static var pictureFiles: [URL] {
        #if os(macOS)
            pictureFiles(on: .general)
        #else
            []
        #endif
    }

    static var svg: Data? {
        #if os(macOS)
            NSPasteboard.general.data(forType: NSPasteboard.PasteboardType(UTType.svg.identifier))
        #else
            UIPasteboard.general.data(forPasteboardType: UTType.svg.identifier)
        #endif
    }

    static var hasPicture: Bool {
        #if os(macOS)
            NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: onlyPictures)
                || NSPasteboard.general.canReadItem(withDataConformingToTypes: [UTType.image.identifier])
        #else
            UIPasteboard.general.hasImages || UIPasteboard.general.contains(pasteboardTypes: [UTType.svg.identifier])
        #endif
    }

    /// The bytes of a copied picture.
    static var pictureData: Data? {
        #if os(macOS)
            let pasteboard = NSPasteboard.general
            for type in [UTType.png, .jpeg, .gif, .tiff, .heic, .image] {
                if let data = pasteboard.data(forType: NSPasteboard.PasteboardType(type.identifier)) { return data }
            }
            return nil
        #else
            let pasteboard = UIPasteboard.general
            for type in [UTType.png, .jpeg, .gif, .heic] {
                if let data = pasteboard.data(forPasteboardType: type.identifier) { return data }
            }
            return pasteboard.image?.pngData()
        #endif
    }

    #if os(macOS)
        static func pictureFiles(on pasteboard: NSPasteboard) -> [URL] {
            pasteboard.readObjects(forClasses: [NSURL.self], options: onlyPictures) as? [URL] ?? []
        }

        private static let onlyPictures: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier],
        ]
    #endif
}

extension DocumentModel {
    func canPerform(_ action: ObjectAction) -> Bool {
        switch action {
        case .copy, .cut, .duplicate, .delete, .layer, .copyFormat, .exportSelection, .moveToNewLayer: !selection.isEmpty
        case .pasteFormat: !selection.isEmpty && preferences.copiedFormat != nil
        case .paste: SystemClipboard.hasText || SystemClipboard.hasPicture
        case .selectAll: !page.editable.isEmpty
        case .saveToLibrary: selectedPicture != nil && ImageLibrary.shared.isReady
        default: canArrange(action)
        }
    }

    private func canArrange(_ action: ObjectAction) -> Bool {
        switch action {
        case let .moveToLayer(id): !page.moving(selection, toLayer: id).isEmpty
        case .group: selection.count > 1
        case .merge: page.canMerge(selection)
        case .unmerge: page.canUnmerge(selection)
        case .ungroup: page.objects.contains { selection.contains($0.id) && $0.group != nil }
        case .align: page.unitCount(selection) > 1
        case .distributeHorizontally, .distributeVertically: page.unitCount(selection) > 2
        default: false
        }
    }

    // swiftlint:disable:next cyclomatic_complexity
    func perform(_ action: ObjectAction) {
        endEditing()
        if !action.speaksForItself { note(action == .selectAll ? action.name : described(action.name, on: selection)) }
        let old = session.drawing
        // After pasting or merging, the selection is what came of it.
        defer { if session.drawing != old { remember(action.name, on: selection) } }
        switch action {
        case .copy: copySelection()
        case .cut:
            copySelection()
            perform(page.removing(selection))
        case .paste:
            pasteFromClipboard()
            if session.drawing != old { note(described(action.name, on: selection)) }
        case .duplicate: add(page.copies(of: selection), keepsLayers: true, x: 20, y: 20)
        case .delete: perform(page.removing(selection))
        case .selectAll:
            tool = .select
            select(Set(page.editable.map(\.id)))
        case .copyFormat: preferences.copiedFormat = page.objects.last { selection.contains($0.id) }.map(ObjectFormat.init)
        default: if !performSpecial(action) { perform(arranging(action)) }
        }
    }

    /// The actions that are more than a change of the selected objects.
    private func performSpecial(_ action: ObjectAction) -> Bool {
        switch action {
        case .pasteFormat: if let format = preferences.copiedFormat { perform(page.changing(selection, format.apply)) }
        case .merge: mergeSelection()
        case .unmerge: unmergeSelection()
        case .exportSelection: (exportsSelection, showsExport) = (true, true)
        case .saveToLibrary: saveToLibrary()
        case .moveToNewLayer: namesNewLayer = true
        default: return false
        }
        return true
    }

    private func unmergeSelection() {
        let (commands, ids) = session.drawing.unmerging(selection, on: page), others = selection
        perform(commands)
        select(others.union(ids).intersection(page.editable.map(\.id)))
    }

    private func mergeSelection() {
        guard let (commands, id) = page.merging(selection) else {
            note("Not merged: the shapes must all touch or overlap, without a hole between them.")
            return beep()
        }
        perform(commands)
        select([id])
    }

    /// The picture that is selected, if it is the only thing that is.
    var selectedPicture: DrawingShape? {
        selection.count == 1 ? selection.first.flatMap(shape).flatMap { $0.image == nil ? nil : $0 } : nil
    }

    private func arranging(_ action: ObjectAction) -> [EditCommand] {
        switch action {
        case .group: page.grouping(selection)
        case .ungroup: page.ungrouping(selection)
        case let .layer(layer): page.moving(selection, to: layer)
        case let .moveToLayer(id): page.moving(selection, toLayer: id)
        case let .align(alignment): page.aligning(selection, alignment)
        case .distributeHorizontally: page.distributing(selection, .horizontal)
        case .distributeVertically: page.distributing(selection, .vertical)
        default: []
        }
    }

    func nudge(x: Double, y: Double) {
        guard !selection.isEmpty else { return }
        carryOut(page.moving(selection, x: x, y: y), joining: "nudge")
        note("Nudge", on: selection)
    }

    /// The layers for a menu, foremost first, and whether everything that is selected is on one.
    var layerChoices: [(layer: DrawingLayer, isOn: Bool)] {
        let used = Set(page.objects.filter { selection.contains($0.id) }.map { page.layer(of: $0).id })
        return page.allLayers.reversed().map { ($0, used == [$0.id]) }
    }

    private func copySelection() {
        guard !selection.isEmpty else { return }
        SystemClipboard.text = Clipboard.text(for: page.copies(of: selection))
    }

    /// Objects from DevDraw or draw.io come first, then picture files, then a picture, then any other text. A file copied in Finder also has its name
    /// as text and its icon as a picture, so the file itself goes before both.
    private func pasteFromClipboard() {
        let text = SystemClipboard.hasText ? SystemClipboard.text : nil
        if let text, Clipboard.objects(in: text) != nil || DrawioClipboard.read(text) != nil { return paste(text) }
        let files = SystemClipboard.pictureFiles
        if !files.isEmpty { return importInBackground { await $0.importPictures(files) } }
        // Design apps copy SVG as plain text.
        if let svg = SystemClipboard.svg ?? text.flatMap(Self.svg) { return importInBackground { await $0.importPictures([("Pasted.svg", svg)]) } }
        if SystemClipboard.hasPicture, let data = SystemClipboard.pictureData, paste(picture: data) { return }
        text.map(paste)
    }

    private func importInBackground(_ action: @escaping @MainActor (DocumentModel) async -> Void) { Task { await action(self) } }

    private static func svg(_ text: String) -> Data? {
        let start = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard start.hasPrefix("<svg") || (start.hasPrefix("<?xml") && start.contains("<svg")), start.hasSuffix("</svg>") else { return nil }
        return Data(start.utf8)
    }

    /// Adds a picture in the middle of what is on screen. False if the data is not a picture.
    @discardableResult
    func paste(picture data: Data) -> Bool {
        guard let (image, width, height) = PictureImport.picture(from: data) else { return false }
        var shape = DrawingShape(id: "image", kind: .image, x: 0, y: 0, width: width, height: height)
        shape.image = image
        addCentered([.shape(shape)])
        return true
    }

    /// Pastes objects, or makes a text box of any other text.
    func paste(_ text: String) {
        if let objects = Clipboard.objects(in: text) {
            // Beside the original if that is still there, or else in its old place.
            let isHere = objects.contains { object in
                guard var original = session.drawing.object(object.id) else { return false }
                original.layer = nil
                return original == object
            }
            let shift = isHere ? 20.0 : 0
            // If that place is not on screen, nobody would see what was pasted.
            if let box = Self.box(of: objects), let screen = visibleRect(), !screen.isEmpty,
               !screen.contains(CGPoint(x: box.midX + shift, y: box.midY + shift)) { return addCentered(objects) }
            return add(objects, x: shift, y: shift)
        }
        if let drawio = DrawioClipboard.read(text) {
            if drawio.objects.isEmpty { return beep() }
            return addCentered(drawio.objects)
        }
        let clean = LabelSource.normalized(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.utf16.count <= LabelLimits.maxLabelLength else { return }
        var box = DrawingShape(id: "text", kind: .text, x: screenCenter.x - 120, y: screenCenter.y - 12, width: 240, height: 24)
        box.label.text = clean
        box.label.style.color = preferences.look.textColor
        if let height = renderer.textHeight(of: box) { box.height = max(box.height, height.rounded(.up)) }
        add([.shape(box)], x: 0, y: 0)
    }

    /// Keeps the objects where they are to each other, with their middle in the middle of what is on screen.
    /// - Parameter middle: where their middle goes instead.
    func addCentered(_ objects: [DrawingObject], at middle: CGPoint? = nil) {
        guard let box = Self.box(of: objects) else { return add(objects, x: 0, y: 0) }
        let middle = middle ?? screenCenter
        add(objects, x: (middle.x - box.midX).rounded(), y: (middle.y - box.midY).rounded())
    }

    /// The space that objects take, or nil if they have no place of their own.
    private static func box(of objects: [DrawingObject]) -> CGRect? {
        let corners: [DrawingPoint] = objects.flatMap { object -> [DrawingPoint] in
            switch object {
            case let .shape(shape): shape.frame.corners
            case let .connector(line): line.points + [line.from.place, line.to.place].compactMap { if case let .free(point) = $0 { point } else { nil } }
            }
        }
        guard let first = corners.first else { return nil }
        return corners.reduce(CGRect(x: first.x, y: first.y, width: 0, height: 0)) { $0.union(CGRect(x: $1.x, y: $1.y, width: 0, height: 0)) }
    }

    func beep() {
        #if os(macOS)
            NSSound.beep()
        #endif
    }

    /// - Parameter keepsLayers: each goes to the layer it names, and not to the active one.
    private func add(_ objects: [DrawingObject], keepsLayers: Bool = false, x: Double, y: Double) {
        if !keepsLayers, explainBlockedLayer() { return beep() }
        let layer = keepsLayers || page.layers.isEmpty ? nil : activeLayer.id
        let (commands, ids) = session.drawing.adding(objects, to: page, layer: layer, x: x, y: y)
        perform(commands)
        tool = .select
        select(ids.intersection(page.objects.map(\.id)))
    }
}
