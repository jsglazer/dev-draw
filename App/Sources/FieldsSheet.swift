import DevDrawCore
import DevStyleKit
import SwiftUI

/// Adds data fields to a picture of the library and puts them where they belong. Those in the text of an SVG are listed, but belong to its file.
struct FieldsSheet: View {
    private struct Row: Identifiable {
        let id = UUID()
        var name: String
        var field: ImageField
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dsTheme) private var theme
    let library: ImageLibrary
    let item: ImageLibrary.Item
    @State private var picture: ImageLibrary.Picture?
    @State private var rows: [Row] = []
    @State private var problem: String?

    var body: some View {
        #if os(macOS)
            VStack(spacing: 0) {
                form
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Save", action: save).keyboardShortcut(.defaultAction).disabled(!canSave)
                }
                .padding([.horizontal, .bottom], 20)
                .pushButtons()
            }
            .frame(width: 520, height: 640)
        #else
            NavigationStack {
                form
                    .navigationTitle("Data Fields")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                        ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(!canSave) }
                    }
            }
        #endif
    }

    private static func isValid(_ name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespaces)
        return !name.isEmpty && !name.contains("{") && !name.contains("}")
    }

    private var canSave: Bool { picture != nil && rows.allSatisfy { Self.isValid($0.name) } }

    /// The fields as they would be saved.
    private var fields: [ImageField] {
        rows.map { row in
            var field = row.field
            field.text = field.text.isEmpty ? "{{\(row.name.trimmingCharacters(in: .whitespaces))}}" : field.text
            return field
        }
    }

    private var form: some View {
        Form {
            Section {
                if let picture {
                    spots(picture)
                } else if problem == nil { ProgressView() }
                if let problem { Text(problem).foregroundStyle(theme.color("error")) }
            } header: { Text(item.id) } footer: {
                Text("Drag a dot to move its field. Values take the place of the names once a picture in a drawing is linked to a row of a data file.")
                    .font(.callout).foregroundStyle(theme.color("muted"))
            }
            if let own = picture?.ownFields, !own.isEmpty {
                Section("In the SVG file") { ForEach(own.indices, id: \.self) { Text(own[$0].text).foregroundStyle(theme.color("muted")) } }
            }
            Section("Added here") {
                ForEach($rows) { row in rowView(row) }
                Button("Add Field", systemImage: "plus", action: add).help("Add Field").disabled(picture == nil || rows.count >= 50)
            }
        }
        .formStyle(.grouped).pushButtons()
        .task {
            do {
                let new = try await library.picture(item)
                rows = new.addedFields.map { Row(name: $0.names.count == 1 && $0.text == "{{\($0.names[0])}}" ? $0.names[0] : $0.text, field: $0) }
                picture = new
            } catch { problem = error.localizedDescription }
        }
    }

    private func add() {
        // Below each other, starting near the top.
        let y = min(0.95, 0.15 + 0.15 * Double(rows.count % 6))
        rows.append(Row(name: "field\(rows.count + 1)", field: ImageField(text: "", place: DrawingPoint(x: 0.5, y: y))))
    }

    private func rowView(_ row: Binding<Row>) -> some View {
        VStack(alignment: .leading) {
            HStack {
                TextField("Name", text: Binding { row.wrappedValue.name } set: { row.wrappedValue.name = $0; row.wrappedValue.field.text = "" })
                    .autocorrectionDisabled()
                Button("Remove \(row.wrappedValue.name)", systemImage: "xmark.circle") { rows.removeAll { $0.id == row.wrappedValue.id } }
                    .labelStyle(.iconOnly).buttonStyle(.panelIcon).help("Remove")
            }
            HStack {
                Slider(value: row.field.size, in: 0.02 ... 0.4) { Text("Size") }
                Picker("Align", selection: row.field.alignment) {
                    Label("Left", systemImage: "text.alignleft").tag(HorizontalAlignment.left)
                    Label("Centre", systemImage: "text.aligncenter").tag(HorizontalAlignment.center)
                    Label("Right", systemImage: "text.alignright").tag(HorizontalAlignment.right)
                }
                .pickerStyle(.segmented).labelStyle(.iconOnly).labelsHidden().fixedSize()
                Toggle("Bold", systemImage: "bold", isOn: row.field.isBold).toggleStyle(.button).labelStyle(.iconOnly).help("Bold")
                    .modifier(ButtonFeedback(clicks: row.wrappedValue.field.isBold ? 1 : 0))
            }
            ColorRow(name: "Colour", color: row.field.color)
        }
    }

    /// The picture as it will look, with a dot at the place of each field that can be moved.
    private func spots(_ picture: ImageLibrary.Picture) -> some View {
        let shown = picture.preview(picture.ownFields + fields.filter { !$0.names.isEmpty }, side: 800)
        return ZStack { shown?.resizable() }
            .overlay {
                GeometryReader { space in
                    ForEach($rows) { row in
                        let place = row.wrappedValue.field.place
                        Circle().fill(theme.color("accent")).stroke(.white, lineWidth: 1.5).frame(width: 12, height: 12)
                            .frame(width: 30, height: 30).contentShape(.circle)
                            .position(x: place.x * space.size.width, y: place.y * space.size.height)
                            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("picture")).onChanged { drag in
                                row.wrappedValue.field.place = DrawingPoint(
                                    x: min(1, max(0, drag.location.x / space.size.width)), y: min(1, max(0, drag.location.y / space.size.height)),
                                )
                            })
                            .help(row.wrappedValue.name)
                            .accessibilityLabel("Place of \(row.wrappedValue.name)")
                    }
                }
                .coordinateSpace(.named("picture"))
            }
            .aspectRatio(picture.width / picture.height, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: 260)
            .padding(12)
    }

    private func save() {
        do {
            try library.setFields(fields, of: item)
            dismiss()
        } catch { problem = error.localizedDescription }
    }
}
