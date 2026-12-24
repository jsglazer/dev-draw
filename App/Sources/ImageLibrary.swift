import DevDrawCore
import DevDrawRender
import Foundation
import Observation

/// The pictures in a folder of the user's choice, for use in any drawing.
@MainActor
@Observable
final class ImageLibrary {
    struct Item: Identifiable, Hashable, Sendable {
        let url: URL
        /// Changes when the file or its list of fields does.
        let version: [Date?]
        var id: String { url.lastPathComponent }
        var name: String { url.deletingPathExtension().lastPathComponent }
    }

    /// A picture that is ready for a drawing.
    struct Picture: Equatable, Sendable {
        let image: ShapeImage
        let width, height: Double
        /// Found in the text of an SVG. They cannot be changed here.
        let ownFields: [ImageField]
        /// Added in the app.
        var addedFields: [ImageField]
        var fields: [ImageField] { ownFields + addedFields }
        var fieldNames: [String] { fields.flatMap(\.names).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
    }

    enum Problem: LocalizedError {
        case noFolder, notAPicture(String), unreadable(String)

        var errorDescription: String? {
            switch self {
            case .noFolder: "Choose a folder for the image library in the settings first."
            case let .notAPicture(name): "“\(name)” is not a JPEG, PNG or SVG picture that can be used. A picture can have at most 12 MB."
            case let .unreadable(name): "“\(name)” cannot be read now."
            }
        }
    }

    static let shared = ImageLibrary(defaults: .standard)
    static let extensions = ["jpg", "jpeg", "png", "svg"]
    private static let key = "imageLibrary"
    nonisolated static let maxSize = 12 * 1024 * 1024

    private(set) var folder: URL?
    private(set) var items: [Item] = []
    /// Why the folder cannot be used.
    private(set) var problem: String?
    /// Nil forgets everything when the app quits, for tests.
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private var isOpen = false
    @ObservationIgnored private var pictures: [Item: Picture] = [:]

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        guard let bookmark = defaults?.data(forKey: Self.key) else { return }
        do {
            var isStale = false
            #if os(macOS)
                let url = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI], bookmarkDataIsStale: &isStale)
            #else
                let url = try URL(resolvingBookmarkData: bookmark, options: .withoutUI, bookmarkDataIsStale: &isStale)
            #endif
            open(url)
            if isStale { try? remember(url) }
        } catch { problem = "The folder of the image library was moved or deleted, or access to it has expired. Choose it again." }
    }

    var isReady: Bool { folder != nil }
    var folderName: String? { folder?.lastPathComponent }

    // MARK: The folder

    func choose(_ url: URL) throws {
        let isNew = url.startAccessingSecurityScopedResource()
        defer { if isNew { url.stopAccessingSecurityScopedResource() } }
        try remember(url)
        open(url)
    }

    /// Pictures and lists of fields are written here, so this permission is for writing as well, unlike that for data files.
    private func remember(_ url: URL) throws {
        #if os(macOS)
            let bookmark = try url.bookmarkData(options: .withSecurityScope)
        #else
            let bookmark = try url.bookmarkData()
        #endif
        defaults?.set(bookmark, forKey: Self.key)
    }

    /// Access to the folder stays open while it is in use.
    private func open(_ url: URL) {
        close()
        isOpen = url.startAccessingSecurityScopedResource()
        folder = url
        load()
    }

    private func close() {
        if isOpen { folder?.stopAccessingSecurityScopedResource() }
        (isOpen, folder, items, pictures, problem) = (false, nil, [], [:], nil)
    }

    func forget() {
        close()
        defaults?.removeObject(forKey: Self.key)
    }

    /// Looks for new, changed and deleted files.
    func load() {
        guard let folder else { return }
        do {
            let files = try FileManager.default.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: .skipsHiddenFiles,
            )
            let new = files.filter { Self.extensions.contains($0.pathExtension.lowercased()) }.map { url in
                Item(url: url, version: [Self.date(of: url), Self.date(of: Self.fieldFile(of: url))])
            }.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
            if new != items { items = new }
            pictures = pictures.filter { new.contains($0.key) }
            problem = nil
        } catch {
            items = []
            problem = "The folder “\(folder.lastPathComponent)” cannot be read. \(error.localizedDescription)"
        }
    }

    private static func date(of url: URL) -> Date? { (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date }
    /// Named after the whole file, so `cpu.svg` and `cpu.png` have one each.
    nonisolated static func fieldFile(of url: URL) -> URL { url.appendingPathExtension("fields.json") }

    // MARK: Pictures

    /// Reads a picture. The files are read away from the main thread, because one in the cloud may first have to be downloaded.
    func picture(_ item: Item) async throws -> Picture {
        if let known = pictures[item] { return known }
        let name = item.url.lastPathComponent
        let (data, list) = try await Task.detached {
            guard let data = Self.contents(of: item.url) else { throw Problem.unreadable(name) }
            return (data, Self.contents(of: Self.fieldFile(of: item.url)))
        }.value
        var picture = try await Self.picture(from: data, name: name)
        picture.addedFields = list.flatMap { ImageFieldFile.read($0) } ?? []
        pictures[item] = picture
        return picture
    }

    /// An SVG or any other picture, ready for a drawing.
    static func picture(from data: Data, name: String) async throws -> Picture {
        guard data.count <= maxSize else { throw Problem.notAPicture(name) }
        if let (image, width, height) = PictureImport.picture(from: data) {
            return Picture(image: image, width: width, height: height, ownFields: [], addedFields: [])
        }
        guard let svg = SVGPicture(data) else { throw Problem.notAPicture(name) }
        let shown = shownSize(svg.width, svg.height)
        guard let png = await SVGRaster.png(of: svg.data, width: shown.width, height: shown.height), let image = ShapeImage(format: .png, bytes: [UInt8](png))
        else { throw Problem.notAPicture(name) }
        return Picture(image: image, width: shown.width, height: shown.height, ownFields: svg.fields, addedFields: [])
    }

    private static func shownSize(_ width: Double, _ height: Double) -> (width: Double, height: Double) {
        let scale = min(1, PictureImport.maxSide / max(width, height))
        return (max(1, (width * scale).rounded()), max(1, (height * scale).rounded()))
    }

    nonisolated static func contents(of url: URL) -> Data? {
        var data: Data?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: nil) { data = try? Data(contentsOf: $0) }
        return data
    }

    // MARK: Changing

    /// Copies picture files into the folder. A file with the same name is never replaced.
    /// They are read away from the main thread, because one in the cloud may first have to be downloaded.
    func add(_ urls: [URL]) async throws {
        guard folder != nil else { throw Problem.noFolder }
        defer { load() }
        for url in urls {
            let isOpen = url.startAccessingSecurityScopedResource()
            defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
            guard Self.extensions.contains(url.pathExtension.lowercased()) else { throw Problem.notAPicture(url.lastPathComponent) }
            let (contents, fields) = await Task.detached { (Self.contents(of: url), Self.contents(of: Self.fieldFile(of: url))) }.value
            guard let data = contents else { throw Problem.unreadable(url.lastPathComponent) }
            let isPicture = url.pathExtension.lowercased() == "svg" ? SVGPicture(data) != nil : PictureImport.picture(from: data) != nil
            guard isPicture, data.count <= Self.maxSize else { throw Problem.notAPicture(url.lastPathComponent) }
            try write(
                data,
                named: url.deletingPathExtension().lastPathComponent,
                as: url.pathExtension.lowercased(),
                fields: fields,
            )
        }
    }

    /// Saves a picture of a drawing with its fields, but not the data they are linked to.
    /// - Returns: the name of the file.
    @discardableResult
    func save(_ shape: DrawingShape, named name: String) throws -> String {
        guard folder != nil else { throw Problem.noFolder }
        guard let image = shape.image, let (data, type) = image.format == .gif ? PictureImport.png(of: image).map({ ($0, "png") })
            : (image.bytes, image.format == .png ? "png" : "jpg") else { throw Problem.notAPicture(name) }
        defer { load() }
        return try write(data, named: name, as: type, fields: shape.fields.isEmpty ? nil : Data(ImageFieldFile.write(shape.fields)))
    }

    @discardableResult
    private func write(_ data: Data, named name: String, as type: String, fields: Data?) throws -> String {
        guard let folder else { throw Problem.noFolder }
        var number = 1
        while true {
            let url = folder.appending(path: (number == 1 ? name : "\(name) \(number)") + "." + type)
            number += 1
            // The list of fields of a picture that was deleted must not end up on another one.
            if FileManager.default.fileExists(atPath: url.path) || FileManager.default.fileExists(atPath: Self.fieldFile(of: url).path) { continue }
            try data.write(to: url, options: .withoutOverwriting)
            try fields?.write(to: Self.fieldFile(of: url), options: .withoutOverwriting)
            return url.lastPathComponent
        }
    }

    /// Deletes pictures and their lists of fields from the folder. On a Mac they go to the Trash.
    /// - Parameter usesTrash: false deletes them at once, for tests.
    func remove(_ items: [Item], usesTrash: Bool = true) async throws {
        guard folder != nil else { throw Problem.noFolder }
        defer { load() }
        for item in items {
            // Away from the main thread, because a folder in the cloud can take a while to answer.
            try await Task.detached {
                try Self.discard(item.url, usesTrash: usesTrash)
                let fields = Self.fieldFile(of: item.url)
                if FileManager.default.fileExists(atPath: fields.path) { try Self.discard(fields, usesTrash: usesTrash) }
            }.value
        }
    }

    private nonisolated static func discard(_ url: URL, usesTrash: Bool) throws {
        var refusal: NSError?, result = Result<Void, any Error>.success(())
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &refusal) { url in
            result = Result {
                #if os(macOS)
                    if usesTrash { return try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
                #endif
                try FileManager.default.removeItem(at: url)
            }
        }
        if let refusal { throw refusal }
        try result.get()
    }

    /// Replaces the fields that were added in the app.
    func setFields(_ fields: [ImageField], of item: Item) throws {
        let url = Self.fieldFile(of: item.url)
        if fields.isEmpty, !FileManager.default.fileExists(atPath: url.path) { return }
        try Data(ImageFieldFile.write(fields)).write(to: url, options: .atomic)
        load()
    }
}

/// Which pictures of the library are selected, by their IDs.
struct LibrarySelection: Equatable {
    private(set) var ids: Set<String> = []
    /// Where a range starts.
    private var anchor: String?

    func contains(_ id: String) -> Bool { ids.contains(id) }

    /// - Parameters:
    ///   - shown: all that are shown, in their order. Nothing else stays selected.
    ///   - adds: adds it to the others, or takes it away.
    ///   - extends: selects everything from the last one that was picked up to this one.
    mutating func pick(_ id: String, of shown: [String], adds: Bool = false, extends: Bool = false) {
        ids.formIntersection(shown)
        if extends, let anchor, let start = shown.firstIndex(of: anchor), let end = shown.firstIndex(of: id) {
            let range = Set(shown[min(start, end) ... max(start, end)])
            ids = adds ? ids.union(range) : range
            return
        }
        if adds { ids.formSymmetricDifference([id]) } else { ids = [id] }
        anchor = id
    }
}

extension DocumentModel {
    /// What pictures carry while they are dragged from the library to the page. The names of files have no slash.
    private static let dragMark = "devdraw-library:"
    static func dragText(for items: [ImageLibrary.Item]) -> String { dragMark + items.map(\.id).joined(separator: "/") }

    /// The pictures of the library that are dragged. None for any other text.
    static func draggedItems(_ text: String, in library: ImageLibrary = .shared) -> [ImageLibrary.Item] {
        guard text.hasPrefix(dragMark) else { return [] }
        return text.dropFirst(dragMark.count).split(separator: "/").compactMap { name in library.items.first { $0.id == name } }
    }

    /// Adds pictures of the library to the drawing and selects them.
    /// - Parameter point: where the middle of the first one goes. The middle of the screen without one.
    /// - Returns: why some were not added, or nil.
    @discardableResult
    func insert(_ items: [ImageLibrary.Item], from library: ImageLibrary = .shared, at point: CGPoint? = nil) async -> String? {
        let start = point ?? screenCenter
        var added: Set<DrawingObject.ID> = [], problems: [String] = []
        for (index, item) in items.enumerated() {
            // Several do not cover each other completely.
            let count = page.objects.count, middle = CGPoint(x: start.x + 20 * Double(index), y: start.y + 20 * Double(index))
            if let problem = await insert(item, from: library, at: middle) { problems.append(problem) } else if page.objects.count > count {
                added.formUnion(selection)
            } else { break }
        }
        if items.count > 1, !added.isEmpty { select(added.intersection(page.editable.map(\.id))) }
        return problems.isEmpty ? nil : problems.joined(separator: "\n")
    }

    /// Adds a picture of the library to the drawing.
    /// - Parameter point: where its middle goes. The middle of the screen without one.
    /// - Returns: why it was not added, or nil.
    @discardableResult
    func insert(_ item: ImageLibrary.Item, from library: ImageLibrary = .shared, at point: CGPoint? = nil) async -> String? {
        do {
            let picture = try await library.picture(item)
            var shape = DrawingShape(id: "image", kind: .image, x: 0, y: 0, width: picture.width, height: picture.height)
            shape.image = picture.image
            shape.fields = picture.fields
            endEditing()
            let count = page.objects.count
            addCentered([.shape(shape)], at: point)
            // If the layer is locked, the status bar says so instead.
            if page.objects.count > count {
                note(described("Insert \(item.name)", on: selection))
                remember("Insert", on: selection)
            }
            return nil
        } catch {
            note(error.localizedDescription)
            return error.localizedDescription
        }
    }

    func saveToLibrary(_ library: ImageLibrary = .shared) {
        guard let shape = selectedPicture else { return }
        do {
            let name = try library.save(shape, named: shape.id)
            note("Saved to the image library as “\(name)”")
        } catch { note(error.localizedDescription) }
    }
}
