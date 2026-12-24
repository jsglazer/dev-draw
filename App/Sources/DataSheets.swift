import DevDrawCore
import DevStyleKit
import SwiftUI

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
                Form { content }.formStyle(.grouped).pushButtons()
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(action, action: finish).keyboardShortcut(.defaultAction).disabled(!canFinish)
                }
                .padding([.horizontal, .bottom], 20)
                .pushButtons()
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

struct LinkSheet: View {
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

struct QuerySheet: View {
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
