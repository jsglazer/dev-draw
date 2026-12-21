import DevDrawCore
import Foundation
import Observation

/// Turns a folder or file that the user picked into something that can be saved, and back. Tests replace this.
struct Bookmarks: Sendable {
    var make: @Sendable (URL) throws -> Data
    var resolve: @Sendable (Data) throws -> (url: URL, isStale: Bool)

    static let system = Bookmarks(make: { url in
        #if os(macOS)
            try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
        #else
            try url.bookmarkData()
        #endif
    }, resolve: { data in
        var isStale = false
        #if os(macOS)
            let url = try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI], bookmarkDataIsStale: &isStale)
        #else
            let url = try URL(resolvingBookmarkData: data, options: .withoutUI, bookmarkDataIsStale: &isStale)
        #endif
        return (url, isStale)
    })
}

/// The folders and data files that the user has given DevDraw access to on this device. They are never stored in a drawing.
@MainActor
@Observable
final class DataAccess {
    struct Item: Codable, Identifiable, Equatable {
        var path: String
        let isFolder: Bool
        var bookmark: Data
        var id: String { path }
        var name: String { DataPath.fileName(of: path) }
    }

    static let shared = DataAccess(defaults: .standard)
    private static let key = "dataAccess"

    private(set) var items: [Item] { didSet { defaults?.set(try? JSONEncoder().encode(items), forKey: Self.key) } }
    /// Nil forgets everything when the app quits, for tests.
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private let bookmarks: Bookmarks

    init(defaults: UserDefaults?, bookmarks: Bookmarks = .system) {
        self.defaults = defaults
        self.bookmarks = bookmarks
        items = defaults?.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Item].self, from: $0) } ?? []
    }

    /// Remembers something the user picked just now.
    func add(_ url: URL, isFolder: Bool) throws {
        let isOpen = url.startAccessingSecurityScopedResource()
        defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
        let item = try Item(path: DataDisk.path(of: url), isFolder: isFolder, bookmark: bookmarks.make(url))
        items = items.filter { $0.path != item.path } + [item]
    }

    func remove(_ item: Item) { items.removeAll { $0.id == item.id } }

    /// Reads linked files, away from the main thread: a file in the cloud may first have to be downloaded.
    func read(_ links: [DataLink], for drawing: URL?) async -> [String: Result<String, DataFileError>] {
        let (grants, opened) = open()
        defer { for url in opened { url.stopAccessingSecurityScopedResource() } }
        let access = DataFileAccess(grants: grants, files: DataDisk())
        let path = drawing.map(DataDisk.path)
        return await Task.detached {
            Dictionary(links.map { ($0.alias, access.text(of: $0.path, for: path)) }) { first, _ in first }
        }.value
    }

    /// Asks the system for access to everything in the list.
    private func open() -> (grants: [DataGrant], opened: [URL]) {
        var opened: [URL] = []
        var items = items
        let grants = items.indices.flatMap { index -> [DataGrant] in
            let item = items[index]
            guard let (url, isStale) = try? bookmarks.resolve(item.bookmark) else {
                return [DataGrant(path: item.path, isFolder: item.isFolder, isValid: false)]
            }
            if url.startAccessingSecurityScopedResource() { opened.append(url) }
            let path = DataDisk.path(of: url), isReadable = FileManager.default.isReadableFile(atPath: path)
            // The system follows a file that was renamed. Many programs do that with the old version of a file before they write a new one in its place,
            // so the permission stays with the old path, where the next version will be. Only the renamed file can be read until then.
            if !item.isFolder, path != item.path {
                return [DataGrant(path: item.path, isFolder: false, isValid: false), DataGrant(path: path, isFolder: false, isValid: isReadable)]
            }
            // A folder that was moved is found again under its new path.
            if isStale || path != item.path, let bookmark = try? bookmarks.make(url) {
                items[index].path = path
                items[index].bookmark = bookmark
            }
            return [DataGrant(path: path, isFolder: item.isFolder, isValid: isReadable)]
        }
        if items != self.items { self.items = items }
        return (grants, opened)
    }
}

/// Linked data files on the real disk. Nothing here writes.
struct DataDisk: DataFileSystem {
    /// How long a file in the cloud may take to arrive.
    private static let patience = 30.0

    /// The real path if the system tells it, or else the one in the URL.
    static func path(of url: URL) -> String { (try? DataDisk().realPath(of: url.path)) ?? url.path }

    /// Asks the system where an opened file really is, which follows every symbolic link.
    func realPath(of path: String) throws -> String {
        let file = open(path, O_RDONLY | O_NONBLOCK)
        guard file >= 0 else { throw errno == ENOENT ? DataFileError.notFound : .unreadable }
        defer { close(file) }
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard fcntl(file, F_GETPATH, &buffer) == 0 else { throw DataFileError.unreadable }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    func contents(of path: String) throws -> [UInt8] {
        let coordinator = NSFileCoordinator()
        let giveUp = DispatchWorkItem { coordinator.cancel() }
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.patience, execute: giveUp)
        defer { giveUp.cancel() }
        var result: Result<[UInt8], any Error> = .failure(DataFileError.unreadable)
        var problem: NSError?
        coordinator.coordinate(readingItemAt: URL(fileURLWithPath: path), options: .withoutChanges, error: &problem) { url in
            result = Result {
                // Not more than a file may have, so a huge one cannot fill the memory. One byte more shows that it is too large.
                let file = try FileHandle(forReadingFrom: url)
                defer { try? file.close() }
                return try Array(file.read(upToCount: DataFileAccess.maxSize + 1) ?? Data())
            }
        }
        if problem != nil { throw DataFileError.unreadable }
        return try result.get()
    }
}
