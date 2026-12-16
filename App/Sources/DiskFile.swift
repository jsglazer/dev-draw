import DevDrawCore
import Foundation

/// A drawing's file on the real disk. Call `replace` only inside a coordinated write to the same URL, as both document classes do.
struct DiskFile: DrawingFile {
    let url: URL

    func contents() throws -> [UInt8]? {
        do {
            return try Array(Data(contentsOf: url, options: .uncached))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    /// Everything slow happens before the check, so only a moment is left in which a program that ignores file coordination could interfere.
    func replace(with bytes: [UInt8], check: ([UInt8]?) throws -> Void) throws {
        let files = FileManager.default
        let staging = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? files.removeItem(at: staging) }
        let new = staging.appending(path: url.lastPathComponent)
        try Data(bytes).write(to: new)
        let current = try contents()
        try check(current)
        if current == nil {
            try files.moveItem(at: new, to: url)
        } else {
            _ = try files.replaceItemAt(url, withItemAt: new)
        }
    }
}

/// A folder for conflict copies. Where the app has no access, creating a file fails and the next folder is tried.
struct DiskFolder: ConflictCopyFolder {
    let url: URL

    func create(_ name: String, bytes: [UInt8]) throws -> URL? {
        let file = url.appending(path: name)
        do {
            try Data(bytes).write(to: file, options: .withoutOverwriting)
            return file
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            return nil
        }
    }
}

/// Tells when a file is written, replaced, renamed or deleted, by any program.
///
/// `NSFilePresenter` alone is not enough: it misses writes in place and deletions by programs that do not use file coordination, which is most of them.
/// It is still needed for files that a provider such as iCloud or Dropbox updates on the iPad.
@MainActor
private final class FileEvents {
    private let onChange: () -> Void
    private var source: (any DispatchSourceFileSystemObject)?
    private var watched: URL?

    init(onChange: @escaping () -> Void) { self.onChange = onChange }

    deinit { source?.cancel() }

    /// Watches the file that is at the URL now. A replacement is a different file, so this is called again after each change.
    func watch(_ url: URL) {
        let isSameFile = source != nil && watched == url
        guard !isSameFile else { return }
        source?.cancel()
        source = nil
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let events: DispatchSource.FileSystemEvent = [.write, .extend, .delete, .rename, .link]
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: events, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.fileChanged() }
        }
        source.setCancelHandler { close(descriptor) }
        source.activate()
        self.source = source
        watched = url
    }

    private func fileChanged() {
        if source?.data.isDisjoint(with: [.delete, .rename, .link]) == false {
            // The name now belongs to another file, or to none. The next look at the disk starts watching again.
            source?.cancel()
            source = nil
        }
        onChange()
    }
}

/// Looks at a drawing's file whenever something may have happened to it, and tells the model what is there.
@MainActor
final class DiskWatcher {
    private let model: DocumentModel
    private weak var document: (any NSFilePresenter & DocumentHost)?
    /// Called with the file's modification date once its content is known to the app, so the system does not report the same change again.
    private let didRead: (Date) -> Void
    private var events: FileEvents?
    private var isReading = false
    private var mustReadAgain = false

    init(model: DocumentModel, document: any NSFilePresenter & DocumentHost, didRead: @escaping (Date) -> Void) {
        self.model = model
        self.document = document
        self.didRead = didRead
        events = FileEvents { [weak self] in self?.check() }
    }

    /// Call after opening, after every save, and when the system reports a change.
    func check() {
        guard !isReading else { mustReadAgain = true; return }
        guard let document, let url = document.drawingURL else { return }
        isReading = true
        // Before reading, so that nothing that happens after the read is missed.
        events?.watch(url)
        let ticket = model.session.beginDiskRead()
        Task {
            var found = await Self.read(url, for: document)
            // Some programs replace a file by deleting it first, and the news that it was renamed can come late. So one look is not enough to call it
            // deleted.
            for _ in 0 ..< 15 {
                guard case .missing? = found?.state, self.document?.drawingURL == url else { break }
                try? await Task.sleep(for: .milliseconds(100))
                found = await Self.read(url, for: document)
            }
            isReading = false
            // A renamed file is read again under its new name.
            let isCurrent = self.document?.drawingURL == url
            if isCurrent, let found {
                if model.endDiskRead(found.state, ticket: ticket) == .readAgain {
                    try? await Task.sleep(for: .milliseconds(50))
                    mustReadAgain = true
                } else if let date = found.date { didRead(date) }
            }
            if mustReadAgain || !isCurrent {
                mustReadAgain = false
                check()
            }
        }
    }

    private struct Reading: Sendable {
        let state: DrawingSession.DiskState
        let date: Date?
    }

    /// Nil if the file exists but cannot be read now, for example because it is not downloaded. Saving then fails with the system's own message.
    private static func read(_ url: URL, for presenter: any NSFilePresenter) async -> Reading? {
        let coordinator = NSFileCoordinator(filePresenter: presenter)
        return await withCheckedContinuation { continuation in
            let intent = NSFileAccessIntent.readingIntent(with: url, options: .withoutChanges)
            coordinator.coordinate(with: [intent], queue: OperationQueue()) { @Sendable error in
                if let error {
                    let isMissing = (error as? CocoaError)?.code == .fileReadNoSuchFile || (error as? CocoaError)?.code == .fileNoSuchFile
                    continuation.resume(returning: isMissing ? Reading(state: .missing, date: nil) : nil)
                    return
                }
                let date = try? FileManager.default.attributesOfItem(atPath: intent.url.path)[.modificationDate] as? Date
                guard let bytes = try? DiskFile(url: intent.url).contents() else {
                    let exists = FileManager.default.fileExists(atPath: intent.url.path)
                    continuation.resume(returning: exists ? nil : Reading(state: .missing, date: nil))
                    return
                }
                continuation.resume(returning: Reading(state: .contents(bytes), date: date))
            }
        }
    }
}

/// What the user reads when a drawing cannot be opened or saved.
struct DrawingError: LocalizedError {
    let errorDescription: String?
    let recoverySuggestion: String?

    init(_ description: String, _ suggestion: String? = nil) {
        errorDescription = description
        recoverySuggestion = suggestion
    }

    init(_ error: UnreadableDrawingError) {
        self.init("The drawing cannot be opened.", Self.list(error.issues))
    }

    static let saveBlocked = DrawingError(
        "The drawing was not saved, because its file was changed by someone else.",
        "Choose which version to keep at the top of the drawing's window. Your changes are still here.",
    )

    static let createdElsewhere = DrawingError("The drawing was created but could not be opened.", "It is in the folder you chose. Tap it there to open it.")

    /// The first few problems, one per line.
    static func list(_ issues: [DrawingIssue]) -> String {
        let shown = issues.prefix(4).map(\.text)
        return (shown + (issues.count > shown.count ? ["…and \(issues.count - shown.count) more."] : [])).joined(separator: "\n")
    }
}
