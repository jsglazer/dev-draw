import DevDrawCore
import Foundation
import Observation

/// Everything that can have a shortcut of the user's choice.
///
/// What every app has in common, such as Copy, Undo and Save, keeps the shortcut it has everywhere.
enum AppCommand: Hashable {
    case object(ObjectAction)
    case tool(CanvasTool)
    case zoomIn, zoomOut, actualSize
    case showInspector, showData, reloadData, linkData
    case showLayers, floatLayers, newLayer
    case showLibrary
    case export, print, importPictures
    case toggleGrid, look
    /// Goes through the shapes, the polygon and the freehand line.
    case nextShape

    struct Entry {
        let command: AppCommand
        /// The name in the shortcuts file.
        let id: String
        let title: String
        var standard: KeyShortcut?
    }

    static let all: [Entry] = [
        Entry(command: .importPictures, id: "importPictures", title: "Import Pictures…"),
        Entry(command: .export, id: "export", title: "Export…", standard: KeyShortcut("e", [.command, .shift])),
        Entry(command: .print, id: "print", title: "Print…", standard: KeyShortcut("p")),
        Entry(command: .object(.duplicate), id: "duplicate", title: ObjectAction.duplicate.title, standard: KeyShortcut("d")),
        Entry(command: .object(.copyFormat), id: "copyFormat", title: ObjectAction.copyFormat.title, standard: KeyShortcut("c", [.command, .option])),
        Entry(command: .object(.pasteFormat), id: "pasteFormat", title: ObjectAction.pasteFormat.title, standard: KeyShortcut("v", [.command, .option])),
        Entry(command: .object(.group), id: "group", title: ObjectAction.group.title, standard: KeyShortcut("g")),
        Entry(command: .object(.ungroup), id: "ungroup", title: ObjectAction.ungroup.title, standard: KeyShortcut("g", [.command, .shift])),
        Entry(command: .object(.merge), id: "merge", title: ObjectAction.merge.title),
        Entry(command: .object(.unmerge), id: "unmerge", title: ObjectAction.unmerge.title),
        Entry(command: .object(.layer(.front)), id: "bringToFront", title: "Bring to Front", standard: KeyShortcut("]", [.command, .shift])),
        Entry(command: .object(.layer(.forward)), id: "bringForward", title: "Bring Forward", standard: KeyShortcut("]")),
        Entry(command: .object(.layer(.backward)), id: "sendBackward", title: "Send Backward", standard: KeyShortcut("[")),
        Entry(command: .object(.layer(.back)), id: "sendToBack", title: "Send to Back", standard: KeyShortcut("[", [.command, .shift])),
        Entry(command: .object(.align(.left)), id: "alignLeft", title: "Align Left"),
        Entry(command: .object(.align(.center)), id: "alignCentres", title: "Align Centres"),
        Entry(command: .object(.align(.right)), id: "alignRight", title: "Align Right"),
        Entry(command: .object(.align(.top)), id: "alignTop", title: "Align Top"),
        Entry(command: .object(.align(.middle)), id: "alignMiddles", title: "Align Middles"),
        Entry(command: .object(.align(.bottom)), id: "alignBottom", title: "Align Bottom"),
        Entry(command: .object(.distributeHorizontally), id: "distributeHorizontally", title: "Distribute Horizontally"),
        Entry(command: .object(.distributeVertically), id: "distributeVertically", title: "Distribute Vertically"),
        Entry(command: .tool(.select), id: "toolSelect", title: "Select"),
        Entry(command: .tool(.nodes), id: "toolNodes", title: "Edit Nodes"),
        Entry(command: .tool(.shape(.rectangle)), id: "toolRectangle", title: "Rectangle"),
        Entry(command: .tool(.roundedRectangle), id: "toolRoundedRectangle", title: "Rounded Rectangle"),
        Entry(command: .tool(.shape(.ellipse)), id: "toolEllipse", title: "Ellipse"),
        Entry(command: .tool(.shape(.diamond)), id: "toolDiamond", title: "Diamond"),
        Entry(command: .tool(.shape(.triangle)), id: "toolTriangle", title: "Triangle"),
        Entry(command: .tool(.shape(.parallelogram)), id: "toolParallelogram", title: "Parallelogram"),
        Entry(command: .tool(.shape(.cylinder)), id: "toolCylinder", title: "Cylinder"),
        Entry(command: .tool(.shape(.text)), id: "toolText", title: "Text"),
        Entry(command: .tool(.line), id: "toolLine", title: "Line"),
        Entry(command: .tool(.arrow), id: "toolArrow", title: "Arrow"),
        Entry(command: .tool(.polygon), id: "toolPolygon", title: "Polygon"),
        Entry(command: .tool(.freeform), id: "toolFreehand", title: "Draw Freehand"),
        Entry(command: .nextShape, id: "nextShape", title: "Next Shape"),
        Entry(command: .look, id: "newObjectLook", title: "Look of New Objects…"),
        Entry(command: .toggleGrid, id: "grid", title: "Grid"),
        Entry(command: .actualSize, id: "actualSize", title: "Actual Size", standard: KeyShortcut("0")),
        Entry(command: .zoomIn, id: "zoomIn", title: "Zoom In", standard: KeyShortcut("=")),
        Entry(command: .zoomOut, id: "zoomOut", title: "Zoom Out", standard: KeyShortcut("-")),
        Entry(command: .showInspector, id: "inspector", title: "Inspector", standard: KeyShortcut("i", [.command, .option])),
        Entry(command: .showData, id: "linkedData", title: "Linked Data", standard: KeyShortcut("l", [.command, .option])),
        Entry(command: .showLayers, id: "layers", title: "Layers"),
        Entry(command: .floatLayers, id: "layersWindow", title: "Layers in a Separate Window"),
        Entry(command: .newLayer, id: "newLayer", title: "New Layer"),
        Entry(command: .showLibrary, id: "imageLibrary", title: "Image Library"),
        Entry(command: .linkData, id: "linkData", title: "Link Data File…"),
        Entry(command: .reloadData, id: "reloadData", title: "Reload Data", standard: KeyShortcut("r")),
    ]

    var entry: Entry? { Self.all.first { $0.command == self } }

    /// Single keys, which count while nothing is selected. With a shape selected, they write into it.
    static let plainKeys: [(key: String, command: AppCommand)] = [
        ("s", .tool(.select)), ("n", .tool(.nodes)), ("g", .toggleGrid), ("l", .tool(.line)), ("d", .nextShape), ("c", .look), ("f", .linkData),
        ("r", .reloadData), ("e", .export), ("p", .print), ("t", .tool(.shape(.text))), ("a", .tool(.arrow)),
    ]

    /// What `nextShape` goes through.
    static let shapeTools: [CanvasTool] = [
        .shape(.rectangle), .roundedRectangle, .shape(.ellipse), .shape(.diamond), .shape(.triangle), .shape(.parallelogram), .shape(.cylinder), .polygon,
        .freeform,
    ]

    /// Says more exactly what it did, or only opens a dialog and says so once something came of it.
    fileprivate var speaksForItself: Bool {
        switch self {
        case .object, .toggleGrid, .nextShape, .export, .print, .importPictures, .linkData: true
        default: false
        }
    }

    /// The name with the keys that do the same, for a tooltip.
    @MainActor var help: String {
        let title = entry?.title.replacing("…", with: "") ?? ""
        let keys = [Shortcuts.shared[self]?.symbols, Self.plainKeys.first { $0.command == self }?.key.uppercased()].compactMap(\.self)
        return keys.isEmpty ? title : "\(title) (\(keys.joined(separator: " or ")))"
    }
}

/// The shortcuts in use, read from a file that the user can change.
@MainActor
@Observable
final class Shortcuts {
    #if os(macOS)
        static let shared = Shortcuts(url: .applicationSupportDirectory.appending(path: "shortcuts.json"))
    #else
        /// Files shows this folder under On My iPad.
        static let shared = Shortcuts(url: .documentsDirectory.appending(path: "shortcuts.json"))
    #endif

    /// The shortcuts that all apps share.
    private static let reserved: [KeyShortcut: String] = [
        KeyShortcut("n"): "New", KeyShortcut("o"): "Open", KeyShortcut("w"): "Close", KeyShortcut("s"): "Save",
        KeyShortcut("s", [.command, .shift]): "Duplicate the file", KeyShortcut("z"): "Undo", KeyShortcut("z", [.command, .shift]): "Redo",
        KeyShortcut("x"): "Cut", KeyShortcut("c"): "Copy", KeyShortcut("v"): "Paste", KeyShortcut("a"): "Select All", KeyShortcut("q"): "Quit",
        KeyShortcut("h"): "Hide", KeyShortcut("h", [.command, .option]): "Hide Others", KeyShortcut("m"): "Minimize", KeyShortcut(","): "Settings",
        KeyShortcut("f", [.command, .control]): "Full Screen",
    ]
    private static let commands = AppCommand.all.map { ShortcutFile.Command(id: $0.id, standard: $0.standard) }

    let url: URL
    private(set) var file = ShortcutFile(commands)

    init(url: URL) {
        self.url = url
        load()
    }

    subscript(command: AppCommand) -> KeyShortcut? { command.entry.flatMap { file.shortcuts[$0.id] } }

    /// What the file says, or what it would say if there were one.
    var text: String {
        (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) } ?? standardText
    }

    var standardText: String { String(decoding: ShortcutFile.template(Self.commands), as: UTF8.self) }

    /// Reads the file again. Without one, the standard shortcuts count.
    func load() {
        let new = (try? Data(contentsOf: url)).map(read) ?? ShortcutFile(Self.commands)
        if new != file { file = new }
    }

    /// What a text would do as the file.
    func read(_ bytes: some Sequence<UInt8>) -> ShortcutFile { ShortcutFile(Self.commands, reserved: Self.reserved, reading: Array(bytes)) }

    func save(_ text: String) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .atomic)
        load()
    }
}

extension DocumentModel {
    func canPerform(_ command: AppCommand) -> Bool {
        switch command {
        case let .object(action): canPerform(action)
        case .reloadData: !data.links.isEmpty && !data.isReading
        case .export, .print: !page.objects.isEmpty
        default: true
        }
    }

    func perform(_ command: AppCommand) {
        guard canPerform(command) else { return }
        if !command.speaksForItself, let title = command.entry?.title { note(title.replacing("…", with: "")) }
        switch command {
        case let .object(action): perform(action)
        case let .tool(tool):
            self.tool = tool
            selectsSeveral = false
        case .toggleGrid:
            preferences.usesGrid.toggle()
            note(preferences.usesGrid ? "Show Grid" : "Hide Grid")
        case .nextShape:
            let tools = AppCommand.shapeTools
            let next = tools.firstIndex(of: tool).map { tools[($0 + 1) % tools.count] } ?? tools[0]
            perform(.tool(next))
        case .reloadData: reloadData()
        case .linkData: linkData()
        default: changeView(command)
        }
    }

    private func showDialog(_ command: AppCommand) {
        switch command {
        case .export: showsExport = true
        case .print: showsPrint = true
        case .importPictures: importsPictures = true
        case .look: showsLook = true
        default: break
        }
    }

    /// Commands that change only what is on screen.
    private func changeView(_ command: AppCommand) {
        switch command {
        case .zoomIn: zoom = ZoomRange.step(zoom, by: 1.25)
        case .zoomOut: zoom = ZoomRange.step(zoom, by: 0.8)
        case .actualSize: zoom = 1
        case .showInspector: showsInspector.toggle()
        case .showData: showData()
        case .showLayers: toggleLayersPanel()
        case .floatLayers: toggleLayersWindow()
        case .newLayer: addLayer()
        case .showLibrary: showPanel(.library)
        default: showDialog(command)
        }
    }

    /// A single key that was pressed while nothing is selected. False if it means nothing.
    func performPlainKey(_ key: String) -> Bool {
        guard selection.isEmpty, editingID == nil, let command = AppCommand.plainKeys.first(where: { $0.key == key })?.command, canPerform(command) else {
            return false
        }
        perform(command)
        return true
    }

    private func linkData() {
        showData()
        // Links are relative to the drawing's folder. The panel says so too.
        if host?.drawingURL == nil { note("Save the drawing first, then link a data file") } else { wantsDataFile = true }
    }

    private func reloadData() {
        Task {
            await data.reload()
            if !data.errors.isEmpty { showData() }
        }
    }

    private func showData() { showPanel(.data) }

    private func showPanel(_ tab: InspectorTab) {
        inspectorTab = tab
        showsInspector = true
    }
}
