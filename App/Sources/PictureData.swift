import DevDrawCore
import DevStyleKit
import SwiftUI

/// The part of the inspector that links the fields of a picture to a row of a data file.
struct PictureDataSection: View {
    @Environment(\.dsTheme) private var theme
    let model: DocumentModel
    let picture: DrawingShape

    var body: some View {
        Section("Data fields") {
            let row = model.session.drawing.row(of: picture)
            ForEach(picture.fieldNames, id: \.self) { name in
                LabeledContent(name) {
                    let key = picture.fieldValues[name]
                    Text(key.map { model.variables.value(of: $0) ?? "No value" } ?? "–").foregroundStyle(theme.color("muted")).lineLimit(2)
                        .textSelection(.enabled)
                }
            }
            if let row { LabeledContent("Row", value: "\(row.keyColumn) = \(row.key), in \(row.alias)") }
            if model.data.links.isEmpty {
                Text("Link a data file first. Then choose its row for this picture.").font(.callout).foregroundStyle(theme.color("muted"))
                Button("Link Data File…") { model.perform(.linkData) }.help(AppCommand.linkData.help)
            } else {
                Button(row == nil ? "Link to a Data Row…" : "Change Row…") { model.linkedPicture = picture.id }
                    .help("Fill the fields from a row of a linked file")
            }
            if !picture.fieldValues.isEmpty { Button("Unlink") { _ = model.link(picture.id, to: nil) }.help("Empty the fields again") }
        }
    }
}

extension DocumentModel {
    /// Fills the fields of a picture from a row, as one undo step.
    /// - Returns: why that is not possible, or nil.
    func link(_ id: DrawingObject.ID, to row: (ImageRow, DataSource)?) -> String? {
        do throws(DataError) {
            if try perform(session.drawing.linking(id, to: row)) { note(row == nil ? "Unlink Picture" : "Link Picture to Data", on: [id]) }
            return nil
        } catch { return error.message }
    }
}

/// Chooses the row of a data file for a picture, and the column for each of its fields.
struct RowSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dsTheme) private var theme
    let model: DocumentModel
    let picture: DrawingShape
    @State private var row: ImageRow
    @State private var source: Result<DataSource, DataFileError>?
    @State private var problem: String?

    init(model: DocumentModel, picture: DrawingShape) {
        self.model = model
        self.picture = picture
        let known = model.session.drawing.row(of: picture)
        _row = State(initialValue: known ?? ImageRow(alias: model.data.links.first?.alias ?? "", table: "", keyColumn: "", key: "", columns: [:]))
    }

    private var tables: [String: DataTable] { (try? source?.get())?.tables ?? [:] }
    private var table: DataTable? { tables[row.table] }
    private var canLink: Bool { table != nil && !row.key.isEmpty && !row.columns.isEmpty }

    var body: some View {
        #if os(macOS)
            VStack(spacing: 0) {
                form
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Link", action: link).keyboardShortcut(.defaultAction).disabled(!canLink)
                }
                .padding([.horizontal, .bottom], 20)
                .pushButtons()
            }
            .frame(width: 460, height: 480)
        #else
            NavigationStack {
                form
                    .navigationTitle("Data Row")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                        ToolbarItem(placement: .confirmationAction) { Button("Link", action: link).disabled(!canLink) }
                    }
            }
        #endif
    }

    private var form: some View {
        Form {
            Section("Row") {
                Picker("File", selection: $row.alias) { ForEach(model.data.links) { Text($0.alias).tag($0.alias) } }
                switch source {
                case nil: ProgressView()
                case let .failure(error): Text(error.message).foregroundStyle(theme.color("error"))
                case .success: rowPickers
                }
            }
            if let table, !row.keyColumn.isEmpty {
                Section("Fields") {
                    ForEach(picture.fieldNames, id: \.self) { name in
                        Picker(name, selection: Binding { row.columns[name] ?? "" } set: { row.columns[name] = $0.isEmpty ? nil : $0 }) {
                            Text("None").tag("")
                            ForEach(columns(of: table), id: \.self) { Text($0).tag($0) }
                        }
                    }
                }
            }
            if let problem { Text(problem).foregroundStyle(theme.color("error")) }
        }
        .formStyle(.grouped).pushButtons()
        .task(id: row.alias) {
            source = nil
            let alias = row.alias, new = await model.data.source(for: alias)
            guard alias == row.alias else { return }
            source = new
            if tables[row.table] == nil { row.table = tables.keys.min() ?? "" }
            settle()
        }
        .onChange(of: row.table) { settle() }
        .onChange(of: row.keyColumn) { settle() }
    }

    @ViewBuilder private var rowPickers: some View {
        if tables.count > 1 {
            Picker("Table", selection: $row.table) { ForEach(tables.keys.sorted(), id: \.self) { Text($0.isEmpty ? "The whole file" : $0).tag($0) } }
        }
        if let table {
            let keys = ImageRow.keyColumns(of: table)
            if keys.isEmpty {
                Text("The rows cannot be told apart: no column has a different value in each row.").foregroundStyle(theme.color("error"))
            } else {
                Picker("Find the row by", selection: $row.keyColumn) { ForEach(keys, id: \.self) { Text($0).tag($0) } }
                Picker("Row", selection: $row.key) {
                    if row.key.isEmpty { Text("Choose…").tag("") }
                    ForEach(ImageRow.keys(in: row.keyColumn, of: table), id: \.self) { Text($0).tag($0) }
                }
            }
        } else {
            Text("This file has no table.").foregroundStyle(theme.color("error"))
        }
    }

    /// A query needs a name that only one column has.
    private func columns(of table: DataTable) -> [String] { table.columns.filter { name in !name.isEmpty && table.columns.count { $0 == name } == 1 } }

    /// Keeps what fits the table that is chosen now, and suggests the rest.
    private func settle() {
        guard let table else { return }
        let keys = ImageRow.keyColumns(of: table)
        if !keys.contains(row.keyColumn) { row.keyColumn = keys.first ?? "" }
        if !ImageRow.keys(in: row.keyColumn, of: table).contains(row.key) { row.key = "" }
        let fitting = row.columns.filter { table.columns.contains($0.value) }
        row.columns = fitting.isEmpty ? ImageRow.matches(for: picture.fieldNames, in: table) : fitting
    }

    private func link() {
        guard let source = try? source?.get() else { return }
        problem = model.link(picture.id, to: (row, source))
        if problem == nil { dismiss() }
    }
}
