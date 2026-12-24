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
    @State private var picked = LibrarySelection()
    /// What the user is asked about.
    @State private var doomed: [ImageLibrary.Item] = []
    @State private var asksToDelete = false
    #if os(iOS)
        /// Lets taps add to the picked pictures, for a screen without a Command key.
        @State private var picksSeveral = false
    #endif
    @State private var edited: ImageLibrary.Item?
    @State private var filter = ""
    @State private var picking = Picking.pictures
    @State private var isPicking = false
    @State private var problem: String?

    private enum Picking { case folder, pictures }

    private var items: [ImageLibrary.Item] { library.items.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) } }
    /// Only those that are shown, so that nothing hidden by the filter is deleted.
    private var pickedItems: [ImageLibrary.Item] { items.filter { picked.contains($0.id) } }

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
        .confirmationDialog(deleteQuestion, isPresented: $asksToDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { delete(doomed) }
            Button("Cancel", role: .cancel) {}
        } message: {
            #if os(macOS)
                Text("The files and their data fields go to the Trash. Pictures that are already in a drawing stay there.")
            #else
                Text(
                    "The files and their data fields are deleted from the folder, and you cannot undo this. Pictures that are already in a drawing stay there.",
                )
            #endif
        }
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
            Button("Choose Folder…", systemImage: "folder") { pick(.folder) }.help("You can change it in the settings").pushButtons()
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
            #if os(iOS)
                Button("Select Several", systemImage: picksSeveral ? "checklist.checked" : "checklist") { picksSeveral.toggle() }.help("Select Several")
            #endif
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.panelIcon)
        .padding(12)
        let chosen = pickedItems
        if chosen.count == 1 { preview(chosen[0]) } else if chosen.count > 1 { summary(chosen) }
        message.padding(.horizontal, 12).padding(.bottom, 8)
        ScrollView {
            if items.isEmpty {
                Text(library.items.isEmpty ? "There are no pictures in “\(library.folderName ?? "")” yet." : "Nothing matches.")
                    .font(.callout).foregroundStyle(theme.color("muted")).padding(12)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 6)], spacing: 6) { ForEach(items, content: cell) }.padding([.horizontal, .bottom], 12)
        }
        Text(Self.hint).font(.callout).foregroundStyle(theme.color("muted")).padding(8)
    }

    #if os(macOS)
        private static let hint = "Double-click a picture or drag it to the page. ⌘-click or ⇧-click selects several."
    #else
        private static let hint = "Double-tap a picture or drag it to the page."
    #endif

    private func insert(_ items: [ImageLibrary.Item]) { Task { problem = await model.insert(items, from: library) } }

    private func pick(_ item: ImageLibrary.Item) {
        #if os(macOS)
            let flags = NSEvent.modifierFlags
            picked.pick(item.id, of: items.map(\.id), adds: flags.contains(.command), extends: flags.contains(.shift))
        #else
            picked.pick(item.id, of: items.map(\.id), adds: picksSeveral)
        #endif
    }

    /// What a command on a picture is for: all that are selected if it is one of them, and otherwise only itself.
    private func targets(_ item: ImageLibrary.Item) -> [ImageLibrary.Item] { picked.contains(item.id) ? pickedItems : [item] }

    // MARK: Deleting

    private var deleteQuestion: String { doomed.count == 1 ? "Delete “\(doomed[0].id)” from the library?" : "Delete \(doomed.count) pictures from the library?"
    }

    private func askToDelete(_ items: [ImageLibrary.Item]) {
        doomed = items
        asksToDelete = true
    }

    private func delete(_ items: [ImageLibrary.Item]) {
        Task {
            do {
                try await library.remove(items)
                problem = nil
                model.note("Delete from Image Library: " + (items.count == 1 ? items[0].id : "\(items.count) pictures"))
            } catch { problem = error.localizedDescription }
        }
    }

    // MARK: Pictures

    private func cell(_ item: ImageLibrary.Item) -> some View {
        let isPicked = picked.contains(item.id)
        return VStack(spacing: 2) {
            PictureView(library: library, item: item, side: 128).frame(height: 56)
            Text(item.name).font(.caption).lineLimit(1).truncationMode(.middle)
        }
        .padding(4)
        .frame(maxWidth: .infinity)
        .background(isPicked ? theme.color("accent").opacity(0.22) : .clear, in: .rect(cornerRadius: 6))
        .contentShape(.rect)
        .onTapGesture(count: 2) { insert([item]) }
        .simultaneousGesture(TapGesture().onEnded { pick(item) })
        .onDrag { NSItemProvider(object: DocumentModel.dragText(for: targets(item)) as NSString) }
        .contextMenu {
            let targets = targets(item), several = targets.count > 1 ? " \(targets.count) Pictures" : ""
            Button("Insert" + several) { insert(targets) }
            Button("Edit Data Fields…") { edited = item }.disabled(targets.count > 1)
            Divider()
            Button("Delete\(several)…", role: .destructive) { askToDelete(targets) }
        }
        .help(item.id)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { insert([item]) }
    }

    private func preview(_ item: ImageLibrary.Item) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            PictureView(library: library, item: item, side: 480, showsNames: true).frame(maxWidth: .infinity).frame(height: 150)
            Text(item.id).font(.callout).lineLimit(1).truncationMode(.middle)
            HStack {
                Button("Insert") { insert([item]) }.help("Put it in the middle of the screen")
                Button("Data Fields…") { edited = item }.help("Edit Data Fields")
            }
            .pushButtons()
        }
        .modifier(Framed())
    }

    /// Takes the place of the preview while several are selected.
    private func summary(_ items: [ImageLibrary.Item]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(items.count) pictures selected").font(.callout)
            HStack {
                Button("Insert") { insert(items) }.help("Put them in the middle of the screen")
                Button("Delete…", role: .destructive) { askToDelete(items) }.help("Delete the files from the library's folder")
            }
            .pushButtons()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(Framed())
    }
}

/// The part of the panel about what is selected, between two lines.
private struct Framed: ViewModifier {
    @Environment(\.dsTheme) private var theme

    func body(content: Content) -> some View {
        content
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
