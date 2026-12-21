import DevDrawCore
import DevStyleKit
import SwiftUI
import UniformTypeIdentifiers

/// Linked data files and their values. On iPhone, which is for viewing, it can only reload and give access.
struct DataPanel: View {
    /// What the file picker is open for.
    private enum Picking: Equatable { case newLink, replacement(alias: String), folder }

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
    @State private var filter = ""

    private static let maxShown = 300

    private var data: LinkedData { model.data }

    var body: some View {
        Form {
            filesSection
            if !data.links.isEmpty { valuesSection }
            accessSection
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(theme.color("panel"))
        .accessibilityIdentifier("data-panel")
        .fileImporter(isPresented: $isPicking, allowedContentTypes: picking == .folder ? [.folder] : [.commaSeparatedText, .json]) { result in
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
        .fileDialogDefaultDirectory(model.host?.drawingURL?.deletingLastPathComponent())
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
        isPicking = true
    }

    private func didPick(_ url: URL) {
        switch picking {
        case .newLink: sheet = .link(url)
        case let .replacement(alias): Task { problem = await data.link(url, as: alias) }
        case .folder: Task { problem = await data.allowFolder(url) }
        }
    }

    // MARK: Files

    private var filesSection: some View {
        Section("Linked files") {
            if data.links.isEmpty {
                Text("Link a CSV or JSON file to use its values in labels, such as %results.n%.").font(.callout).foregroundStyle(theme.color("muted"))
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
                        .help("Actions for \(link.alias)")
                        .accessibilityLabel("Actions for \(link.alias)")
                }
            }
            Text(link.path).font(.callout).foregroundStyle(theme.color("muted")).textSelection(.enabled)
            if let error = data.errors[link.alias] { warning("Out of date. " + error, "warning") }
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
                            .help("Actions for \(entry.id)")
                            .accessibilityLabel("Actions for \(entry.id)")
                    }
                    Button("Insert \(entry.id)", systemImage: "text.insert") { model.insertVariable(entry.id) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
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
                        .buttonStyle(.borderless)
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

// MARK: Sheets

/// The frame that both sheets share: a form with Cancel and a button that does it.
private struct DataSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let action: String
    let canFinish: Bool
    let finish: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        #if os(macOS)
            VStack(spacing: 0) {
                Form { content }.formStyle(.grouped)
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(action, action: finish).keyboardShortcut(.defaultAction).disabled(!canFinish)
                }
                .padding([.horizontal, .bottom], 20)
            }
            .frame(width: 480)
            .frame(minHeight: 220, idealHeight: title == QuerySheet.title ? 520 : 240)
        #else
            NavigationStack {
                Form { content }
                    .navigationTitle(title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                        ToolbarItem(placement: .confirmationAction) { Button(action, action: finish).disabled(!canFinish) }
                    }
            }
        #endif
    }
}

private struct LinkSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dsTheme) private var theme
    let data: LinkedData
    let url: URL
    @State private var alias: String
    @State private var problem: String?
    @State private var isLinking = false

    init(data: LinkedData, url: URL) {
        self.data = data
        self.url = url
        _alias = State(initialValue: DataNames.suggestedAlias(for: url.lastPathComponent, taken: data.links.map(\.alias)))
    }

    var body: some View {
        let invalid = data.links.problem(withNewAlias: alias)
        DataSheet(title: "Link File", action: "Link", canFinish: invalid == nil && !isLinking, finish: link) {
            Section {
                LabeledContent("File", value: url.lastPathComponent)
                TextField("Short name", text: $alias).autocorrectionDisabled()
                #if os(iOS)
                    .textInputAutocapitalization(.never)
                #endif
                if let text = invalid ?? problem { Text(text).foregroundStyle(theme.color("error")) }
            } footer: {
                Text("A value is written in a label as %\(alias.isEmpty ? "name" : alias).value%.").font(.callout).foregroundStyle(theme.color("muted"))
            }
        }
    }

    private func link() {
        isLinking = true
        Task {
            problem = await data.link(url, as: alias)
            isLinking = false
            if problem == nil { dismiss() }
        }
    }
}

private struct QuerySheet: View {
    static let title = "Query"
    private static let example = "column WHERE State = \"MS\" AND year >= 2020 UNIQUE SORT year DESC"

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dsTheme) private var theme
    let data: LinkedData
    let old: DataQuery?
    @State private var alias: String
    @State private var written: DataQuery
    @State private var source: Result<DataSource, DataFileError>?

    init(data: LinkedData, firstAlias: String, old: DataQuery?) {
        self.data = data
        self.old = old
        _alias = State(initialValue: firstAlias)
        _written = State(initialValue: old ?? DataQuery(name: "", table: "", query: ""))
    }

    private var tables: [String: DataTable] { (try? source?.get())?.tables ?? [:] }

    /// The query as it is saved. Keyboards like to make quotes curly, which the language does not know.
    private var query: DataQuery {
        guard (try? TableQuery(written.query)) == nil else { return written }
        var straight = written
        for (curly, plain) in ["“": "\"", "”": "\"", "‘": "'", "’": "'"] { straight.query.replace(curly, with: plain) }
        return (try? TableQuery(straight.query)) == nil ? written : straight
    }

    var body: some View {
        let problem = (try? source?.get()).flatMap { data.links.problem(with: query, alias: alias, replacing: old?.name, source: $0) }
        DataSheet(title: Self.title, action: "Save", canFinish: problem == nil && (try? source?.get()) != nil, finish: save) {
            Section {
                Picker("File", selection: $alias) { ForEach(data.links) { Text($0.alias).tag($0.alias) } }.disabled(old != nil)
                if tables.count > 1 {
                    Picker("Table", selection: $written.table) {
                        ForEach(tables.keys.sorted(), id: \.self) { Text($0.isEmpty ? "The whole file" : $0).tag($0) }
                    }
                }
                plain(TextField("Name", text: $written.name))
                plain(TextField("Query", text: $written.query, prompt: Text("column"), axis: .vertical)).lineLimit(2 ... 5).fontDesign(.monospaced)
            } footer: { Text("For example: \(Self.example)").font(.callout).foregroundStyle(theme.color("muted")) }
            Section("Result") { result(problem) }
            if let table = tables[query.table] {
                Section("Columns") { Text(table.columns.joined(separator: ", ")).textSelection(.enabled).foregroundStyle(theme.color("muted")) }
            }
        }
        .task(id: alias) {
            source = await data.source(for: alias)
            if tables[written.table] == nil, let first = tables.keys.min() { written.table = first }
        }
    }

    /// Straight quotes and no corrections, because a query is code.
    private func plain(_ field: some View) -> some View {
        field.autocorrectionDisabled()
        #if os(iOS)
            .textInputAutocapitalization(.never).keyboardType(.asciiCapable)
        #endif
    }

    @ViewBuilder private func result(_ problem: String?) -> some View {
        switch source {
        case nil: ProgressView()
        case let .failure(error): Text(error.message).foregroundStyle(theme.color("error"))
        case let .success(source):
            if query.query.isEmpty {
                Text("Write the name of a column.").foregroundStyle(theme.color("muted"))
            } else if let value = Result(catching: { try query.evaluate(on: source) }).value {
                Text(value ?? "No match").foregroundStyle(value == nil ? theme.color("warning") : theme.color("fg")).textSelection(.enabled)
            }
            if let problem, !(query.name.isEmpty && query.query.isEmpty) { Text(problem).font(.callout).foregroundStyle(theme.color("error")) }
        }
    }

    private func save() {
        guard let source = try? source?.get() else { return }
        data.save(query, alias: alias, replacing: old?.name, source: source)
        dismiss()
    }
}

private extension Result {
    var value: Success? { try? get() }
}
