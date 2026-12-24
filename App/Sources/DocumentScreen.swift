import DevDrawCore
import DevStyleKit
import SwiftUI

/// DevStyle (https://github.com/jsglazer/devstyle) styles the app's interface. It never changes the colours inside a drawing.
@MainActor
enum AppStyle {
    static let store = DevStyleStore()
}

enum ZoomRange {
    static let minimum: CGFloat = 0.25
    static let maximum: CGFloat = 8

    static func step(_ zoom: CGFloat, by factor: CGFloat) -> CGFloat { min(maximum, max(minimum, zoom * factor)) }
}

/// The content of a drawing's window: the page, the toolbar, and a notice when something needs the user's attention.
struct DocumentScreen: View {
    @Environment(\.dsTheme) private var theme
    @Bindable var model: DocumentModel
    /// Closes the drawing, on iPad and iPhone.
    var onDone: () -> Void = {}
    #if os(iOS)
        @State private var showsSettings = false
        private let canEdit = UIDevice.current.userInterfaceIdiom == .pad
        @State private var showsData = false
        @State private var knowsWidth = false
    #else
        private let canEdit = true
    #endif

    var body: some View {
        #if os(macOS)
            content.frame(minWidth: 600, minHeight: 350).toolbar { zoomButtons; panelButtons }
        #else
            NavigationStack {
                content
                    .navigationTitle(model.host?.drawingName ?? "")
                    .navigationBarTitleDisplayMode(.inline)
                    .sheet(isPresented: $showsSettings) { settings }
                    .sheet(isPresented: $showsData) { dataSheet }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Done", action: onDone) }
                        if canEdit { undoButtons }
                        zoomButtons
                        if canEdit {
                            panelButtons
                            ToolbarItem(placement: .primaryAction) { settingsButton }
                        } else {
                            viewerMenu
                        }
                    }
            }
            .tint(theme.color("accent"))
        #endif
    }

    private var content: some View {
        VStack(spacing: 0) {
            DiskNotice(model: model)
            if canEdit {
                ToolStrip(model: model)
                    .fileImporter(isPresented: $model.importsPictures, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
                        switch result {
                        case let .success(urls): Task { await model.importPictures(urls) }
                        case let .failure(error): model.note(error.localizedDescription)
                        }
                    }
            }
            Canvas(model: model, zoom: $model.zoom, background: theme.platformColor("bg"), accent: theme.platformColor("accent"))
                .ignoresSafeArea(.keyboard)
                .ignoresSafeArea(.container, edges: canEdit ? [] : .bottom)
            #if os(iOS)
                .overlay(alignment: .bottomTrailing) { if canEdit, model.layersPlace == .floating { FloatingLayers(model: model) } }
                .clipped()
            #endif
            if model.pageCount > 1 {
                Text("Showing page 1 of \(model.pageCount)").font(.callout).foregroundStyle(theme.color("muted")).padding(6)
            }
            if canEdit { StatusBar(model: model) }
        }
        .background(theme.color("bg"))
        .inspector(isPresented: $model.showsInspector) { InspectorPanel(model: model).inspectorColumnWidth(min: 240, ideal: 270, max: 340) }
        .sheet(isPresented: $model.showsExport) { ExportSheet(model: model) }
        .sheet(isPresented: $model.showsPrint, onDismiss: model.sendPrintJob) { PrintSheet(model: model) }
        .sheet(isPresented: $model.showsLook) { LookSheet(preferences: model.preferences) }
        .sheet(item: Binding { model.linkedPicture.flatMap(model.shape) } set: { model.linkedPicture = $0?.id }) { RowSheet(model: model, picture: $0) }
        .modifier(NewLayerPrompt(model: model))
        #if os(iOS)
            // In a narrow window the inspector would leave little room for the page, or even cover it as a sheet.
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                guard !knowsWidth, width > 0 else { return }
                knowsWidth = true
                model.showsInspector = canEdit && width > 1000
            }
        #endif
    }

    @ToolbarContentBuilder private var panelButtons: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            exportButton
            if canEdit {
                printButton
                Button("Layers", systemImage: "square.3.layers.3d") { model.perform(.showLayers) }.help(AppCommand.showLayers.help)
                Button("Inspector", systemImage: "sidebar.trailing") { model.perform(.showInspector) }.help(AppCommand.showInspector.help)
            }
        }
    }

    private var exportButton: some View {
        Button("Export", systemImage: "square.and.arrow.up") { model.perform(.export) }.disabled(!model.canPerform(.export)).help(AppCommand.export.help)
    }

    private var printButton: some View {
        Button("Print", systemImage: "printer") { model.perform(.print) }.disabled(!model.canPerform(.print)).help(AppCommand.print.help)
    }

    @ToolbarContentBuilder private var zoomButtons: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            // An iPhone has no room for these beside the title. Pinching works there.
            if canEdit {
                Button("Zoom Out", systemImage: "minus.magnifyingglass") { model.perform(.zoomOut) }.help(AppCommand.zoomOut.help)
            }
            Button { model.perform(.actualSize) } label: { Text(model.zoom, format: .percent.precision(.fractionLength(0))).monospacedDigit() }
                .help(AppCommand.actualSize.help)
            if canEdit {
                Button("Zoom In", systemImage: "plus.magnifyingglass") { model.perform(.zoomIn) }.help(AppCommand.zoomIn.help)
            }
        }
    }

    #if os(iOS)
        @ToolbarContentBuilder private var undoButtons: some ToolbarContent {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Undo", systemImage: "arrow.uturn.backward", action: model.undo).disabled(!model.canUndo).help("Undo (⌘Z)")
                Button("Redo", systemImage: "arrow.uturn.forward", action: model.redo).disabled(!model.session.canRedo).help("Redo (⇧⌘Z)")
            }
        }

        private var settingsButton: some View { Button("Settings", systemImage: "gearshape") { showsSettings = true }.help("Settings") }

        /// An iPhone has room for one button.
        private var viewerMenu: some ToolbarContent {
            ToolbarItem(placement: .primaryAction) {
                Menu("More", systemImage: "ellipsis.circle") {
                    exportButton
                    printButton
                    Button("Data", systemImage: "tablecells") { showsData = true }
                    settingsButton
                }
            }
        }

        private var dataSheet: some View {
            NavigationStack {
                DataPanel(model: model, canEdit: false)
                    .navigationTitle("Data")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Done") { showsData = false } }
            }
        }

        private var settings: some View {
            NavigationStack {
                SettingsForm(canEdit: canEdit)
                    .navigationTitle("Settings")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Done") { showsSettings = false } }
            }
        }
    #endif
}

/// Asks for the name of the layer that the selection moves to.
private struct NewLayerPrompt: ViewModifier {
    @Bindable var model: DocumentModel
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: model.namesNewLayer) { if model.namesNewLayer { name = model.nextLayerName } }
            .alert("New Layer", isPresented: $model.namesNewLayer) {
                TextField("Layer name", text: $name)
                Button("Create and Move") { model.moveSelectionToNewLayer(named: name) }
                Button("Cancel", role: .cancel) {}
            } message: { Text("The selected objects move to this layer.") }
    }
}

/// A strip above the page that says what happened to the file and offers the choices there are.
private struct DiskNotice: View {
    @Environment(\.dsTheme) private var theme
    let model: DocumentModel

    var body: some View {
        switch model.session.problem {
        case .conflict:
            notice("The file was changed by someone else while you had unsaved changes. Nothing is saved until you choose.", .warning) {
                Button("Use the Version on Disk", action: model.useDiskVersion).help("You can undo this")
                Button("Keep Mine", action: model.keepMine).help("The version on disk is first saved as a separate copy")
            }
        case let .invalid(issues):
            notice(
                "The file was changed by someone else and cannot be read now. You still see the last good version.",
                .warning,
                detail: DrawingError.list(issues),
            ) {
                Button("Keep Mine", action: model.keepMine).help("The unreadable file is first saved as a separate copy")
            }
        case .missing:
            notice("The file was deleted or moved. The drawing now exists only in this window.", .warning) {
                Button("Save It Again") { model.host?.saveNow() }
            }
        case nil:
            if !model.session.issues.isEmpty {
                notice("Some values in the file could not be used. They are kept as they are.", .info, detail: DrawingError.list(model.session.issues)) {
                    EmptyView()
                }
            }
        }
        if !model.missingFonts.isEmpty {
            notice("Inter is shown instead of fonts that this device does not have: \(model.missingFonts.joined(separator: ", ")).", .info) { EmptyView() }
        }
        switch model.message {
        case let .copySaved(url):
            notice("Your version was kept. The other one is in “\(url.lastPathComponent)”, in \(place(of: url)).", .success) {
                #if os(macOS)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                #endif
                Button("OK", action: model.dismissMessage)
            }
        case let .copyFailed(reason):
            notice("The version on disk could not be copied, so nothing was saved.", .error, detail: reason) { Button("OK", action: model.dismissMessage) }
        case nil: EmptyView()
        }
    }

    private func place(of url: URL) -> String {
        url.deletingLastPathComponent().standardizedFileURL == URL.documentsDirectory.standardizedFileURL ? "DevDraw's own Documents folder" : "the same folder"
    }

    /// Named after the DevStyle colour of each.
    private enum Kind: String {
        case info, success, warning, error

        var icon: String {
            switch self {
            case .info: "info.circle"
            case .success: "checkmark.circle"
            case .warning: "exclamationmark.triangle"
            case .error: "xmark.octagon"
            }
        }
    }

    private func notice(_ text: String, _ kind: Kind, detail: String? = nil, @ViewBuilder buttons: () -> some View) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                message(text, kind, detail)
                Spacer(minLength: 12)
                buttons()
            }
            VStack(alignment: .leading, spacing: 8) {
                message(text, kind, detail)
                HStack(spacing: 12) { buttons() }
            }
        }
        #if os(macOS)
        .pushButtons()
        #else
        .buttonStyle(.bordered)
        #endif
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.color("panel"))
        .overlay(alignment: .bottom) { theme.color("border").frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("disk-notice")
    }

    private func message(_ text: String, _ kind: Kind, _ detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label { Text(text) } icon: { Image(systemName: kind.icon).foregroundStyle(theme.color(kind.rawValue)) }
                .foregroundStyle(theme.color("fg"))
            if let detail { Text(detail).font(.callout).foregroundStyle(theme.color("muted")).textSelection(.enabled) }
        }
    }
}
