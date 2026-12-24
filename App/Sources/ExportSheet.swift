import DevDrawCore
import DevDrawRender
import DevStyleKit
import SwiftUI
import UniformTypeIdentifiers

/// Asks how to export the page, and hands the result to the system: a save panel on the Mac, the share sheet on iPad and iPhone.
struct ExportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dsTheme) private var theme
    let model: DocumentModel
    @AppStorage("exportFormat") private var format = ExportFormat.png
    @AppStorage("exportIsTransparent") private var isTransparent = false
    @AppStorage("exportArea") private var lastArea = AreaChoice.extents
    /// Set when the export was asked for from the menu of an object. It does not change what the next export starts with.
    @State private var ownArea: AreaChoice?
    @AppStorage("exportScale") private var scale = 2
    @State private var problem: String?
    #if os(iOS)
        @State private var shared: SharedFile?
    #endif

    init(model: DocumentModel) {
        self.model = model
        _ownArea = State(initialValue: model.exportsSelection ? .selection : nil)
    }

    private var area: Binding<AreaChoice> {
        Binding { ownArea ?? lastArea } set: { if ownArea == nil { lastArea = $0 } else { ownArea = $0 } }
    }

    var body: some View {
        #if os(macOS)
            VStack(spacing: 0) {
                form
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Export…", action: export).keyboardShortcut(.defaultAction)
                }
                .padding([.horizontal, .bottom], 20)
                .pushButtons()
            }
            .frame(width: 440)
        #else
            NavigationStack {
                form
                    .navigationTitle("Export")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                        ToolbarItem(placement: .confirmationAction) { Button("Export", action: export) }
                    }
            }
            .presentationDetents([.medium, .large])
            .sheet(item: $shared) { file in ShareSheet(url: file.url) {
                model.note("Export “\(file.url.lastPathComponent)”")
                dismiss()
            } }
        #endif
    }

    private var form: some View {
        Form {
            Picker("Format", selection: $format) { ForEach(ExportFormat.allCases) { Text($0.rawValue.uppercased()).tag($0) } }.pickerStyle(.segmented)
            AreaRows(model: model, choice: area)
            if format.isPicture { Picker("Size", selection: $scale) { ForEach([1, 2, 3, 4], id: \.self) { Text("\($0)×").tag($0) } } }
            if format != .jpeg { Toggle("Transparent background", isOn: $isTransparent) }
            if let problem { Text(problem).foregroundStyle(theme.color("error")) }
        }
        .formStyle(.grouped).pushButtons()
    }

    private func export() {
        do {
            var options = ExportOptions(isTransparent: isTransparent, scale: Double(scale))
            options.area = area.wrappedValue.area(in: model)
            let data = try DrawingExporter.data(for: model.page, model.variables, as: format, options)
            let name = (model.host?.drawingName ?? "Drawing") + "." + format.fileExtension
            problem = nil
            #if os(macOS)
                save(data, name)
            #else
                // Each export gets a folder of its own, so the file has the drawing's name. iOS empties this place by itself.
                let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let url = folder.appending(path: name)
                try data.write(to: url)
                shared = SharedFile(url: url)
            #endif
        } catch { problem = error.localizedDescription }
    }

    #if os(macOS)
        private func save(_ data: Data, _ name: String) {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = name
            panel.allowedContentTypes = [format.type]
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url, options: .atomic)
                model.note("Export “\(url.lastPathComponent)”")
                dismiss()
            } catch { problem = error.localizedDescription }
        }
    #endif
}

private extension ExportFormat {
    var type: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .pdf: .pdf
        case .svg: .svg
        }
    }
}

#if os(iOS)
    private struct SharedFile: Identifiable {
        let url: URL
        var id: URL { url }
    }

    /// The system's share sheet, which can also save to Files.
    private struct ShareSheet: UIViewControllerRepresentable {
        let url: URL
        let onDone: () -> Void

        func makeUIViewController(context _: Context) -> UIActivityViewController {
            let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            controller.completionWithItemsHandler = { _, completed, _, _ in if completed { onDone() } }
            return controller
        }

        func updateUIViewController(_: UIActivityViewController, context _: Context) {}
    }
#endif
