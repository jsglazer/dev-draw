#if os(iOS)
    import DevDrawCore
    import Synchronization
    import UIKit

    /// A drawing on iPad and iPhone. `UIDocument` gives autosave and access to iCloud and Dropbox; `DrawingSession` decides what may be loaded and saved.
    ///
    /// `UIDocument` is not marked as belonging to the main thread, but it calls everything here on it, except `writeContents`, `handleError` and the
    /// file presenter methods.
    @MainActor
    final class DrawingDocument: UIDocument, DocumentHost {
        private(set) var model: DocumentModel?
        private var watcher: DiskWatcher?
        /// The save in progress, from the moment its contents are collected until it has ended.
        private var pendingSave: SaveRequest?
        private nonisolated let failure = Mutex<(any Error)?>(nil)

        /// Why the last attempt to open or save failed.
        nonisolated var lastError: (any Error)? { failure.withLock { $0 } }

        // MARK: Main thread

        /// UIKit marks `UIDocument` as unsafe to share between threads. These two are the only places where a reference to it crosses over, and it is
        /// used on the main thread only.
        private struct Reference: @unchecked Sendable { let document: DrawingDocument }

        private nonisolated func onMain<Result: Sendable>(_ body: @MainActor (DrawingDocument) throws -> Result) rethrows -> Result {
            let reference = Reference(document: self)
            return try MainActor.assumeIsolated { try body(reference.document) }
        }

        /// UIKit calls these on the main thread and does not say so.
        private struct Completion: @unchecked Sendable { let handler: ((Bool) -> Void)? }

        func openFile() async -> Bool {
            let success = await withCheckedContinuation { continuation in open { continuation.resume(returning: $0) } }
            checkDisk()
            return success
        }

        /// Saves if necessary and closes. Returns false if the drawing could not be saved; it then stays open.
        func closeFile() async -> Bool {
            await withCheckedContinuation { continuation in close { continuation.resume(returning: $0) } }
        }

        private nonisolated func checkDiskLater() {
            let reference = Reference(document: self)
            Task { @MainActor in reference.document.checkDisk() }
        }

        // MARK: Opening

        override nonisolated func load(fromContents contents: Any, ofType _: String?) throws {
            guard let data = contents as? Data else { throw DrawingError("The drawing cannot be opened.", "It is a folder, not a file.") }
            let session: DrawingSession
            do { session = try DrawingSession(Array(data)) } catch { throw DrawingError(error) }
            onMain { $0.start(session) }
        }

        private func start(_ session: DrawingSession) {
            let model = DocumentModel(session: session)
            model.host = self
            self.model = model
            undoManager = DocumentUndoManager(model: model)
            watcher = DiskWatcher(model: model, document: self) { [weak self] in self?.fileModificationDate = $0 }
        }

        override nonisolated func handleError(_ error: any Error, userInteractionPermitted: Bool) {
            failure.withLock { if $0 == nil { $0 = error } }
            super.handleError(error, userInteractionPermitted: userInteractionPermitted)
        }

        // MARK: DocumentHost

        var drawingName: String { fileURL.deletingPathExtension().lastPathComponent }
        var drawingURL: URL? { fileURL }

        /// The page's own window shows the list of layers.
        func layersPlaceDidChange() {}

        func sessionDidChange() {
            guard let model else { return }
            updateChangeCount(model.session.hasUnsavedChanges ? .done : .cleared)
        }

        func saveNow() {
            save(to: fileURL, for: .forOverwriting) { [weak self] success in
                MainActor.assumeIsolated { if success { self?.model?.noteSave(isExplicit: true) } }
            }
        }

        // MARK: Saving

        override nonisolated func contents(forType _: String) throws -> Any {
            try onMain { document -> SaveRequest in
                guard let request = document.model?.beginSave(.inPlace) else { throw DrawingError.saveBlocked }
                document.pendingSave = request
                return request
            }
        }

        /// `UIDocument` calls this on a background queue, inside the coordinated write to `url`, so the check in `SaveRequest` and the replacement
        /// belong together.
        override nonisolated func writeContents(
            _ contents: Any, andAttributes _: [AnyHashable: Any]?, safelyTo url: URL, for _: UIDocument.SaveOperation,
        ) throws {
            guard let request = contents as? SaveRequest else { throw CocoaError(.fileWriteUnknown) }
            do { try request.write(to: DiskFile(url: url)) } catch {
                failure.withLock { $0 = error }
                throw error
            }
        }

        override nonisolated func save(to url: URL, for operation: UIDocument.SaveOperation, completionHandler: ((Bool) -> Void)? = nil) {
            failure.withLock { $0 = nil }
            let reference = Reference(document: self), completion = Completion(handler: completionHandler)
            super.save(to: url, for: operation) { success in
                MainActor.assumeIsolated { reference.document.finishSave(success) }
                completion.handler?(success)
            }
        }

        private func finishSave(_ success: Bool) {
            guard let request = pendingSave else { return }
            pendingSave = nil
            let error = success ? nil : lastError ?? CocoaError(.fileWriteUnknown)
            model?.endSave(request, error: error)
            model?.noteSave(isExplicit: false, error: error)
            sessionDidChange()
            checkDisk()
        }

        /// Autosave pauses while the user has to choose between two versions.
        override nonisolated func autosave(completionHandler: ((Bool) -> Void)? = nil) {
            let isPaused = onMain { $0.model?.session.problem != nil && $0.model?.session.hasUnsavedChanges == true }
            guard !isPaused else { completionHandler?(false); return }
            let completion = Completion(handler: completionHandler)
            super.autosave { completion.handler?($0) }
        }

        // MARK: Changes on disk

        func checkDisk() { watcher?.check() }

        /// The default would load the new file over unsaved changes.
        override nonisolated func presentedItemDidChange() {
            checkDiskLater()
        }

        override nonisolated func presentedItemDidMove(to newURL: URL) {
            super.presentedItemDidMove(to: newURL)
            checkDiskLater()
        }

        /// The default would close the drawing. It stays open instead, marked as unsaved.
        override nonisolated func accommodatePresentedItemDeletion(completionHandler: @escaping ((any Error)?) -> Void) {
            checkDiskLater()
            completionHandler(nil)
        }

        /// The system also calls this itself, when the app returns from the background and the file has changed.
        override nonisolated func revert(toContentsOf _: URL, completionHandler: ((Bool) -> Void)? = nil) {
            checkDiskLater()
            completionHandler?(true)
        }
    }
#endif
