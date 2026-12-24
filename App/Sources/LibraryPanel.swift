import DevDrawCore
import DevDrawRender
import DevStyleKit
import SwiftUI
import UniformTypeIdentifiers

/// The pictures of the image library, with a preview of the one that is picked.
struct LibraryPanel: View {
    @Environment(\.dsTheme) private var theme
    let model: DocumentModel
    var library = ImageLibrary.shared
    @State private var picked: String?
    @State private var edited: ImageLibrary.Item?
    @State private var filter = ""
    @State private var picking = Picking.pictures
    @State private var isPicking = false
    @State private var problem: String?

    private enum Picking { case folder, pictures }

    private var items: [ImageLibrary.Item] { library.items.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) } }
    private var pickedItem: ImageLibrary.Item? { library.items.first { $0.id == picked } }

    var body: some View {
        VStack(spacing: 0) {
            if library.isReady { content } else { start }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(theme.color("fg"))
        .background(theme.color("panel"))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library-panel")
        .onAppear { library.load() }
        .fileImporter(
            isPresented: $isPicking, allowedContentTypes: picking == .folder ? [.folder] : [.jpeg, .png, .svg], allowsMultipleSelection: picking == .pictures,
        ) { result in
            attempt {
                let urls = try result.get()
                if picking == .folder { return try urls.first.map(library.choose) ?? () }
                Task {
                    do {
                        try await library.add(urls)
                        model.note("Add to Image Library: " + (urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) pictures"))
                    } catch { problem = error.localizedDescription }
                }
            }
        }
        .sheet(item: $edited) { FieldsSheet(library: library, item: $0) }
    }

    private func attempt(_ action: () throws -> Void) {
        problem = nil
        do { try action() } catch { problem = error.localizedDescription }
    }

    private func pick(_ what: Picking) {
        picking = what
        isPicking = true
    }

    private var start: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose a folder for the pictures that you want to use again. DevDraw shows its JPEG, PNG and SVG files here.")
                .foregroundStyle(theme.color("muted"))
            Button("Choose Folder…", systemImage: "folder") { pick(.folder) }.help("You can change it in the settings")
            message
        }
        .font(.callout)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var message: some View {
        if let text = problem ?? library.problem { Text(text).font(.callout).foregroundStyle(theme.color("error")).textSelection(.enabled) }
    }

    @ViewBuilder private var content: some View {
        HStack(spacing: 8) {
            TextField("Filter", text: $filter, prompt: Text("Filter")).labelsHidden().textFieldStyle(.roundedBorder)
            Button("Add Pictures…", systemImage: "plus") { pick(.pictures) }.help("Copy pictures into the library's folder")
            Button("Look for New Files", systemImage: "arrow.clockwise", action: library.load).help("Look for New Files")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(12)
        if let item = pickedItem { preview(item) }
        message.padding(.horizontal, 12).padding(.bottom, 8)
        ScrollView {
            if items.isEmpty {
                Text(library.items.isEmpty ? "There are no pictures in “\(library.folderName ?? "")” yet." : "Nothing matches.")
                    .font(.callout).foregroundStyle(theme.color("muted")).padding(12)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 6)], spacing: 6) { ForEach(items, content: cell) }.padding([.horizontal, .bottom], 12)
        }
        Text("Double-click a picture or drag it to the page.").font(.callout).foregroundStyle(theme.color("muted")).padding(8)
    }

    private func insert(_ item: ImageLibrary.Item) { Task { problem = await model.insert(item, from: library) } }

    private func cell(_ item: ImageLibrary.Item) -> some View {
        VStack(spacing: 2) {
            PictureView(library: library, item: item, side: 128).frame(height: 56)
            Text(item.name).font(.caption).lineLimit(1).truncationMode(.middle)
        }
        .padding(4)
        .frame(maxWidth: .infinity)
        .background(picked == item.id ? theme.color("accent").opacity(0.22) : .clear, in: .rect(cornerRadius: 6))
        .contentShape(.rect)
        .onTapGesture(count: 2) { insert(item) }
        .simultaneousGesture(TapGesture().onEnded { picked = item.id })
        .onDrag { NSItemProvider(object: DocumentModel.dragText(for: item) as NSString) }
        .contextMenu {
            Button("Insert") { insert(item) }
            Button("Edit Data Fields…") { edited = item }
        }
        .help(item.id)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(picked == item.id ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { insert(item) }
    }

    private func preview(_ item: ImageLibrary.Item) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            PictureView(library: library, item: item, side: 480, showsNames: true).frame(maxWidth: .infinity).frame(height: 150)
            Text(item.id).font(.callout).lineLimit(1).truncationMode(.middle)
            HStack {
                Button("Insert") { insert(item) }.help("Put it in the middle of the screen")
                Button("Data Fields…") { edited = item }.help("Edit Data Fields")
            }
        }
        .padding(12)
        .overlay(alignment: .bottom) { theme.color("border").frame(height: 1) }
        .overlay(alignment: .top) { theme.color("border").frame(height: 1) }
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library-preview")
    }
}

/// A picture of the library with its fields, drawn the way the page draws it.
private struct PictureView: View {
    @Environment(\.dsTheme) private var theme
    let library: ImageLibrary
    let item: ImageLibrary.Item
    /// The longest side, in pixels.
    let side: Double
    var showsNames = false
    @State private var image: Image?
    @State private var names: [String] = []
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 4) {
            if let image {
                image.resizable().scaledToFit()
            } else if let problem {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(theme.color("warning")).help(problem)
                if showsNames { Text(problem).font(.caption).foregroundStyle(theme.color("muted")) }
            } else {
                ProgressView().controlSize(.small)
            }
            if showsNames, !names.isEmpty {
                Text("Fields: \(names.joined(separator: ", "))").font(.caption).foregroundStyle(theme.color("muted")).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: item) {
            do {
                let picture = try await library.picture(item)
                (image, names, problem) = (picture.preview(picture.fields, side: side), picture.fieldNames, nil)
            } catch { (image, names, problem) = (nil, [], error.localizedDescription) }
        }
    }
}

@MainActor
extension ImageLibrary.Picture {
    /// The picture with fields on it.
    /// - Parameter side: the longest side, in pixels.
    func preview(_ fields: [ImageField], side: Double) -> Image? {
        var shape = DrawingShape(id: "image", kind: .image, x: 0, y: 0, width: width, height: height)
        shape.image = image
        shape.fields = fields
        let page = Drawing.blank.applying([.insert(.shape(shape), page: Drawing.blank.pages[0].id, index: 0)]).pages[0]
        var options = ExportOptions(isTransparent: true, scale: min(10, max(0.1, side / max(width, height))))
        options.area = .rectangle(CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = try? DrawingExporter.data(for: page, .none, as: .png, options) else { return nil }
        #if os(macOS)
            return NSImage(data: data).map(Image.init(nsImage:))
        #else
            return UIImage(data: data).map(Image.init(uiImage:))
        #endif
    }
}

// MARK: Fields

/// Adds data fields to a picture of the library and puts them where they belong. Those in the text of an SVG are listed, but belong to its file.
private struct FieldsSheet: View {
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
        .formStyle(.grouped)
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
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Remove")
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
