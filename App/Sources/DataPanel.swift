import DevDrawCore
import DevStyleKit
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// What can be linked. A file ending in `.jsonc` can be known to the device under more than one name.
    static let dataFiles = [.commaSeparatedText, .json] + UTType.types(tag: "jsonc", tagClass: .filenameExtension, conformingTo: nil)
}

/// Linked data files and their values. On iPhone, which is for viewing, it can only reload and give access.
struct DataPanel: View {
    /// What the file picker is open for.
    private enum Picking: Equatable { case newLink, replacement(alias: String), access(alias: String), folder }

    private enum Sheet: Identifiable {
        case link(URL)
        case query(alias: String, DataQuery?)

        var id: String {
            switch self {
            case let .link(url): "link " + url.path
            case let .query(alias, query): "query \(alias).\(query?.name ?? "")"
            }
        }
    }

    @Environment(\.dsTheme) private var theme
    @Bindable var model: DocumentModel
    let canEdit: Bool
    @State private var picking = Picking.newLink
    @State private var isPicking = false
    @State private var sheet: Sheet?
    @State private var problem: String?
    /// A picked file that is linked already.
    @State private var known: (url: URL, alias: String)?
    @State private var filter = ""

    private static let maxShown = 300

    private var data: LinkedData { model.data }

    var body: some View {
        Form {
            filesSection
            if !data.links.isEmpty { valuesSection }
            accessSection
        }
        .formStyle(.grouped).pushButtons()
        .scrollContentBackground(.hidden)
        .background(theme.color("panel"))
        .accessibilityIdentifier("data-panel")
        .fileImporter(isPresented: $isPicking, allowedContentTypes: picking == .folder ? [.folder] : UTType.dataFiles) { result in
            switch result {
            case let .success(url): didPick(url)
            case let .failure(error): problem = error.localizedDescription
            }
        }
        .onChange(of: model.wantsDataFile, initial: true) {
            guard model.wantsDataFile else { return }
            model.wantsDataFile = false
            // The panel may only just have appeared, and cannot present anything before it is there.
            Task { pick(.newLink) }
        }
        .fileDialogDefaultDirectory(startFolder)
        .alert("This file is already linked", isPresented: Binding { known != nil } set: { if !$0 { known = nil } }, presenting: known) { known in
            Button("Refresh \(known.alias)") { Task { problem = await data.link(known.url, as: known.alias) } }
            Button("Cancel", role: .cancel) {}
        } message: { known in Text("“\(known.url.lastPathComponent)” is linked as \(known.alias). Refreshing reads it again and keeps its queries.") }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case let .link(url): LinkSheet(data: data, url: url)
            case let .query(alias, query): QuerySheet(data: data, firstAlias: alias, old: query)
            }
        }
    }

    private func pick(_ what: Picking) {
        picking = what
        problem = nil
        #if os(macOS)
            // The panel of AppKit can say which file is meant, and always starts in the folder it is told.
            if case let .access(alias) = what { return pickAgain(alias) }
        #endif
        isPicking = true
    }

    /// Where the file picker starts: at the file that access is wanted for, or else beside the drawing.
    private var startFolder: URL? {
        if case let .access(alias) = picking, let path = data.link(alias).flatMap(data.path) { return URL(fileURLWithPath: path).deletingLastPathComponent() }
        return model.host?.drawingURL?.deletingLastPathComponent()
    }

    #if os(macOS)
        private func pickAgain(_ alias: String) {
            guard let link = data.link(alias) else { return }
            let panel = NSOpenPanel()
            panel.directoryURL = startFolder
            panel.allowedContentTypes = UTType.dataFiles
            panel.message = "Choose “\(DataPath.fileName(of: link.path))” to let DevDraw read it."
            panel.prompt = "Give Access"
            if panel.runModal() == .OK, let url = panel.url { didPick(url) }
        }
    #endif

    private func didPick(_ url: URL) {
        switch picking {
        case .newLink: if let link = data.existingLink(to: url) { known = (url, link.alias) } else { sheet = .link(url) }
        case let .replacement(alias):
            if let link = data.existingLink(to: url, except: alias) { known = (url, link.alias) } else { Task { problem = await data.link(url, as: alias) } }
        case let .access(alias): Task { problem = await data.giveAccess(to: url, for: alias) }
        case .folder: Task { problem = await data.allowFolder(url) }
        }
    }

    // MARK: Files

    private var filesSection: some View {
        Section("Linked files") {
            if data.links.isEmpty {
                Text("Link a CSV, JSON or JSONC file to use its values in labels, such as %results.n%.").font(.callout).foregroundStyle(theme.color("muted"))
            }
            ForEach(data.links, content: fileRow)
            if canEdit {
                Button("Link File…", systemImage: "link.badge.plus") { pick(.newLink) }
                    .disabled(model.host?.drawingURL == nil).help(AppCommand.linkData.help)
                if model.host?.drawingURL == nil {
                    Text("Save the drawing first. Links are stored relative to its folder.").font(.callout).foregroundStyle(theme.color("muted"))
                }
            }
            if !data.links.isEmpty {
                Button { model.perform(.reloadData) } label: {
                    Label { Text(data.isReading ? "Reading…" : "Reload Data") } icon: { Image(systemName: "arrow.clockwise") }
                }
                .disabled(data.isReading).help(AppCommand.reloadData.help)
            }
            if let problem { warning(problem, "error") }
        }
    }

    private func fileRow(_ link: DataLink) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(link.alias).fontWeight(.semibold)
                Spacer()
                if canEdit {
                    Menu {
                        Button("New Query…") { sheet = .query(alias: link.alias, nil) }
                        Button("Choose Another File…") { pick(.replacement(alias: link.alias)) }
                        Button("Remove", role: .destructive) { data.remove(link.alias) }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .menuIndicator(.hidden)
                        .buttonStyle(.borderless)
                        .modifier(ButtonFeedback())
                        .help("Actions for \(link.alias)")
                        .accessibilityLabel("Actions for \(link.alias)")
                }
            }
            Text(link.path).font(.callout).foregroundStyle(theme.color("muted")).textSelection(.enabled)
            if canEdit {
                Button("Edit in DevData", systemImage: "tablecells.badge.ellipsis") { Task { problem = await data.openInDevData(link) } }
                    .disabled(data.path(of: link) == nil)
                    .help("Open “\(DataPath.fileName(of: link.path))” in DevData. Reload Data shows what you changed there.")
            }
            if let error = data.errors[link.alias] {
                warning("Out of date. " + error, "warning")
                if data.needsAccess.contains(link.alias) {
                    Button("Give Access…") { pick(.access(alias: link.alias)) }.disabled(data.isReading)
                        .help("Choose “\(DataPath.fileName(of: link.path))” so that DevDraw may read it. The name and queries of \(link.alias) stay.")
                }
            }
            ForEach(data.problems[link.alias] ?? [], id: \.self) { Text($0).font(.callout).foregroundStyle(theme.color("muted")) }
        }
    }

    private func warning(_ text: String, _ color: String) -> some View {
        Label { Text(text).foregroundStyle(theme.color("fg")) } icon: {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(theme.color(color))
        }
        .font(.callout)
    }

    // MARK: Values

    private struct Entry: Identifiable {
        let alias: String
        let name: String
        let value: String?
        let query: DataQuery?
        var id: String { alias + "." + name }
    }

    private var entries: [Entry] {
        data.links.flatMap { link in
            let names = Set(link.values.keys).union(link.queries.map(\.name))
            return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { name in
                Entry(alias: link.alias, name: name, value: link.values[name], query: link.queries.first { $0.name == name })
            }
        }
        .filter { filter.isEmpty || $0.id.localizedCaseInsensitiveContains(filter) }
    }

    private var valuesSection: some View {
        Section("Values") {
            TextField("Filter", text: $filter, prompt: Text("Filter")).labelsHidden()
            let entries = entries
            if entries.isEmpty {
                Text(filter.isEmpty ? "A table has no values of its own. Use New Query to take some from it." : "Nothing matches.")
                    .font(.callout).foregroundStyle(theme.color("muted"))
            }
            ForEach(entries.prefix(Self.maxShown), content: row)
            if entries.count > Self.maxShown {
                Text("\(entries.count - Self.maxShown) more. Use the filter to find them.").font(.callout).foregroundStyle(theme.color("muted"))
            }
            if canEdit, data.links.contains(where: { !$0.path.isEmpty }) {
                Button("New Query…", systemImage: "line.3.horizontal.decrease.circle") { sheet = .query(alias: data.links[0].alias, nil) }
                    .help("New Query")
            }
        }
    }

    private func row(_ entry: Entry) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(entry.id).font(.callout).foregroundStyle(theme.color("muted")).lineLimit(1).truncationMode(.middle)
                Spacer()
                if data.isOutdated(entry.id) {
                    Image(systemName: "clock.badge.exclamationmark").foregroundStyle(theme.color("warning")).help("Out of date")
                        .accessibilityLabel("Out of date")
                }
                if canEdit {
                    if let query = entry.query {
                        Menu {
                            Button("Edit Query…") { sheet = .query(alias: entry.alias, query) }
                            Button("Remove", role: .destructive) { data.removeQuery(entry.name, alias: entry.alias) }
                        } label: { Image(systemName: "ellipsis.circle") }
                            .menuIndicator(.hidden)
                            .buttonStyle(.borderless)
                            .modifier(ButtonFeedback())
                            .help("Actions for \(entry.id)")
                            .accessibilityLabel("Actions for \(entry.id)")
                    }
                    Button("Insert \(entry.id)", systemImage: "text.insert") { model.insertVariable(entry.id) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.panelIcon)
                        .help("Insert into the label")
                }
            }
            if let value = entry.value {
                Text(value.isEmpty ? "(empty)" : value).lineLimit(3).textSelection(.enabled)
            } else {
                Text("No value").foregroundStyle(theme.color("error"))
            }
            if let error = data.errors[entry.id] { warning(error, "warning") }
        }
    }

    // MARK: Access

    private var accessSection: some View {
        Section {
            ForEach(data.access.items) { item in
                HStack {
                    Label(item.name, systemImage: item.isFolder ? "folder" : "doc").help(item.path)
                    Spacer()
                    Button("Remove access to \(item.name)", systemImage: "xmark.circle") { data.access.remove(item) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.panelIcon)
                        .help("Remove access to \(item.name)")
                }
            }
            Button("Allow a Folder…", systemImage: "folder.badge.plus") { pick(.folder) }.help("Allow a Folder")
        } header: { Text("Access on this device") } footer: {
            Text("DevDraw reads a linked file only if you have chosen it or a folder that holds it on this device.")
                .font(.callout).foregroundStyle(theme.color("muted"))
        }
    }
}
