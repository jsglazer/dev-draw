import DevDrawCore
import DevStyleKit
import SwiftUI

/// The app's settings: a window on the Mac, a sheet on iPad and iPhone.
struct SettingsForm: View {
    /// An iPhone only shows drawings, so most of this means nothing there.
    let canEdit: Bool
    @Bindable var preferences = CanvasPreferences.shared
    @State private var editsShortcuts = false

    var body: some View {
        Form {
            DSStyleSettingsSection(store: AppStyle.store, appName: "DevDraw")
            if canEdit {
                Section("Canvas") {
                    UnitPicker(preferences: preferences)
                    Toggle("Grid", isOn: $preferences.usesGrid)
                    Toggle("Snap to shapes", isOn: $preferences.snapsToShapes)
                    MergeToggle(preferences: preferences)
                }
                Section("New drawings") { PaperRows(paper: $preferences.newPaper, unit: preferences.unit) }
            }
            FontSection()
            if canEdit {
                LibrarySection(library: .shared)
                ShortcutSection(shortcuts: .shared, editsFile: $editsShortcuts)
            }
        }
        .formStyle(.grouped).pushButtons()
        .sheet(isPresented: $editsShortcuts) { ShortcutEditor(shortcuts: .shared) }
    }
}

/// Shows the fonts that were added to this device, and adds more on iPad and iPhone.
private struct FontSection: View {
    @Environment(\.dsTheme) private var theme
    private let library = FontLibrary.shared
    #if os(iOS)
        @State private var picks = false
        @State private var problem: String?
    #endif

    var body: some View {
        Section("Fonts") {
            #if os(macOS)
                Text("Labels can use every font that is installed on this Mac. Other devices need the same font.").foregroundStyle(theme.color("muted"))
            #else
                ForEach(library.added, id: \.self) { Text($0.rawValue) }
                    .onDelete { rows in attempt { for row in rows.map({ library.added[$0] }) { try library.remove(row) } } }
                Button("Add Font Files…") { picks = true }.help("Add Font Files")
                    .fileImporter(isPresented: $picks, allowedContentTypes: [.font], allowsMultipleSelection: true) { result in
                        attempt {
                            let refused = try library.add(result.get())
                            if !refused.isEmpty { problem = "Not a font: \(refused.joined(separator: ", "))" }
                        }
                    }
                if let problem { Text(problem).foregroundStyle(theme.color("error")) }
            #endif
        }
    }

    #if os(iOS)
        private func attempt(_ action: () throws -> Void) {
            problem = nil
            do { try action() } catch { problem = error.localizedDescription }
        }
    #endif
}

/// The folder of the image library.
private struct LibrarySection: View {
    @Environment(\.dsTheme) private var theme
    let library: ImageLibrary
    @State private var picks = false
    @State private var problem: String?

    var body: some View {
        Section {
            LabeledContent("Folder") { Text(library.folderName ?? "None").help(library.folder?.path ?? "").foregroundStyle(theme.color("muted")) }
            Button(library.folderName == nil ? "Choose Folder…" : "Choose Another Folder…") { picks = true }.help("Choose the folder of the image library")
                .fileImporter(isPresented: $picks, allowedContentTypes: [.folder]) { result in
                    problem = nil
                    do { try library.choose(result.get()) } catch { problem = error.localizedDescription }
                }
            if library.folderName != nil { Button("Stop Using This Folder", action: library.forget).help("The folder and its pictures stay as they are") }
            if let problem = problem ?? library.problem { Text(problem).foregroundStyle(theme.color("error")) }
        } header: { Text("Image library") } footer: {
            Text("The JPEG, PNG and SVG files in this folder are in the Library panel.").font(.callout).foregroundStyle(theme.color("muted"))
        }
    }
}

/// Whether a shape drawn from a corner of another one becomes part of it.
struct MergeToggle: View {
    let preferences: CanvasPreferences
    var onChange: (Bool) -> Void = { _ in }

    var body: some View {
        Toggle(isOn: Binding { preferences.mergesShapes } set: { preferences.mergesShapes = $0; onChange($0) }) {
            Text("Merge shapes started at a corner")
            Text("Also a polygon that ends on the shape or shares two of its corners. Only the outer edge stays.")
        }
    }
}

struct UnitPicker: View {
    let preferences: CanvasPreferences
    var onChange: (MeasureUnit) -> Void = { _ in }

    var body: some View {
        Picker("Units", selection: Binding { preferences.unit } set: { preferences.unit = $0; onChange($0) }) {
            ForEach(MeasureUnit.allCases, id: \.self) { Text("\($0.rawValue.capitalized) (\($0.symbol))").tag($0) }
        }
    }
}

private struct ShortcutSection: View {
    @Environment(\.dsTheme) private var theme
    let shortcuts: Shortcuts
    @Binding var editsFile: Bool

    var body: some View {
        Section("Keyboard shortcuts") {
            ForEach(shortcuts.file.problems, id: \.self) { problem in
                Label { Text(problem) } icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(theme.color("warning")) }
            }
            Button("Edit Shortcuts File…") { editsFile = true }.help("Edit Shortcuts File")
            #if os(macOS)
                Button("Show in Finder") {
                    if !FileManager.default.fileExists(atPath: shortcuts.url.path) { try? shortcuts.save(shortcuts.standardText) }
                    NSWorkspace.shared.activateFileViewerSelecting([shortcuts.url])
                }.help("Show in Finder")
            #endif
            DisclosureGroup("Single keys, when nothing is selected") {
                ForEach(AppCommand.plainKeys, id: \.key) { key, command in LabeledContent(command.entry?.title ?? "", value: key.uppercased()) }
            }
            DisclosureGroup("All commands") {
                ForEach(AppCommand.all, id: \.id) { entry in LabeledContent(entry.title, value: shortcuts[entry.command]?.symbols ?? "–") }
            }
        }
    }
}

/// Edits the shortcuts file as text, because a tablet has no text editor of its own.
private struct ShortcutEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dsTheme) private var theme
    let shortcuts: Shortcuts
    @State private var text = ""
    @State private var problems: [String] = []

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                Text("Write shortcuts such as \"cmd+shift+d\", with cmd, shift, alt and ctrl. An empty text means none.")
                    .font(.callout)
                    .foregroundStyle(theme.color("muted"))
                TextEditor(text: $text)
                    .font(.system(.body, design: .monospaced))
                    .autocorrectionDisabled()
                #if os(iOS)
                    .textInputAutocapitalization(.never)
                #endif
                    .accessibilityIdentifier("shortcuts-file")
                ForEach(problems, id: \.self) { Text($0).font(.callout).foregroundStyle(theme.color("error")) }
            }
            .padding()
            .navigationTitle("Keyboard Shortcuts")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                    ToolbarItem(placement: .automatic) { Button("Standard") { text = shortcuts.standardText } }
                    ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
                }
        }
        #if os(macOS)
        .frame(width: 520, height: 560)
        #endif
        .onAppear { text = shortcuts.text }
    }

    /// Stays open as long as something is wrong.
    private func save() {
        // Keyboards like to make quotation marks curly.
        text = text.replacing("“", with: "\"").replacing("”", with: "\"")
        problems = shortcuts.read(text.utf8).problems
        guard problems.isEmpty else { return }
        do {
            try shortcuts.save(text)
            dismiss()
        } catch { problems = [error.localizedDescription] }
    }
}
