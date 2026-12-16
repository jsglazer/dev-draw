#if os(macOS)
    import AppKit
    import DevDrawCore
    import SwiftUI

    /// A drawing on the Mac. `NSDocument` gives windows, autosave, recent files and renaming; `DrawingSession` decides what may be loaded and saved.
    @objc(DrawingDocument)
    final class DrawingDocument: NSDocument, DocumentHost {
        private(set) var model: DocumentModel?
        private var watcher: DiskWatcher?

        override static var autosavesInPlace: Bool { true }

        // MARK: Opening

        convenience init(type typeName: String) throws {
            self.init()
            fileType = typeName
            try start(DocumentModel.newSession())
        }

        override func read(from data: Data, ofType _: String) throws {
            // AppKit reads documents on the main thread, because `canConcurrentlyReadDocuments` is false.
            try MainActor.assumeIsolated {
                do {
                    // AppKit also comes here to go back to an earlier version of a drawing that is already open.
                    if let model { try model.restore(Array(data)) } else { try start(DrawingSession(Array(data))) }
                } catch let error as UnreadableDrawingError { throw DrawingError(error) }
            }
        }

        private func start(_ session: DrawingSession) {
            let model = DocumentModel(session: session)
            model.showsInspector = true
            model.host = self
            self.model = model
            undoManager = DocumentUndoManager(model: model)
            watcher = DiskWatcher(model: model, document: self) { [weak self] in self?.fileModificationDate = $0 }
        }

        override func makeWindowControllers() {
            guard let model else { return }
            checkDisk()
            let content = NSHostingController(rootView: DocumentScreen(model: model).devStyle(AppStyle.store, requested: nil))
            content.sceneBridgingOptions = [.toolbars]
            let window = NSWindow(contentViewController: content)
            window.setContentSize(NSSize(width: 1220, height: 900))
            window.styleMask.insert([.resizable, .miniaturizable, .closable, .titled])
            window.center()
            let controller = NSWindowController(window: window)
            controller.shouldCascadeWindows = true
            addWindowController(controller)
        }

        // MARK: DocumentHost

        var drawingName: String { fileURL?.deletingPathExtension().lastPathComponent ?? displayName }
        var drawingURL: URL? { fileURL }

        func sessionDidChange() {
            guard let model else { return }
            updateChangeCount(model.session.hasUnsavedChanges ? .changeDone : .changeCleared)
        }

        func saveNow() {
            guard let url = fileURL, let type = fileType else { return save(nil) }
            save(to: url, ofType: type, for: .saveOperation) { [weak self] error in
                if let error { self?.presentErrorInWindow(error) }
            }
        }

        private func presentErrorInWindow(_ error: any Error) {
            guard let window = windowForSheet else { return }
            presentError(error, modalFor: window, delegate: nil, didPresent: nil, contextInfo: nil)
        }

        // MARK: Saving

        /// `NSDocument` calls this inside the coordinated write to `url`, so the check in `SaveRequest` and the replacement belong together.
        /// It does so on the main thread, because `canAsynchronouslyWrite` is false.
        override func writeSafely(to url: URL, ofType _: String, for operation: NSDocument.SaveOperationType) throws {
            try MainActor.assumeIsolated { try write(to: url, for: operation) }
        }

        private func write(to url: URL, for operation: NSDocument.SaveOperationType) throws {
            guard let model else { return }
            switch operation {
            case .saveToOperation, .autosaveElsewhereOperation:
                // A copy that does not become this document's file.
                try DiskFile(url: url).replace(with: DrawingWriter.write(model.session.drawing)) { _ in }
            default:
                guard let request = model.beginSave(url == fileURL ? .inPlace : .toNewFile) else { throw DrawingError.saveBlocked }
                do {
                    try request.write(to: DiskFile(url: url))
                    model.endSave(request)
                } catch {
                    model.endSave(request, error: error)
                    throw error is DiskChangedError ? DrawingError.saveBlocked : error
                }
            }
        }

        override func save(
            to url: URL, ofType typeName: String, for operation: NSDocument.SaveOperationType, completionHandler: @escaping ((any Error)?) -> Void,
        ) {
            super.save(to: url, ofType: typeName, for: operation) { [weak self] error in
                self?.sessionDidChange()
                // Watches the new file. After an error it finds out what is on disk now: AppKit refuses some saves before they get to `write`.
                self?.checkDisk()
                completionHandler(error)
            }
        }

        /// Autosave pauses while the user has to choose between two versions.
        override func autosave(withImplicitCancellability isImplicit: Bool, completionHandler: @escaping ((any Error)?) -> Void) {
            if fileURL != nil, model?.session.problem != nil, model?.session.hasUnsavedChanges == true {
                completionHandler(isImplicit ? CocoaError(.userCancelled) : DrawingError.saveBlocked)
            } else {
                super.autosave(withImplicitCancellability: isImplicit, completionHandler: completionHandler)
            }
        }

        // MARK: Changes on disk

        func checkDisk() { watcher?.check() }

        /// The default would load the new file over unsaved changes, or ask in its own way.
        override nonisolated func presentedItemDidChange() {
            Task { @MainActor in checkDisk() }
        }

        override nonisolated func presentedItemDidMove(to newURL: URL) {
            super.presentedItemDidMove(to: newURL)
            Task { @MainActor in checkDisk() }
        }

        /// The default would close the window. The drawing stays open instead, marked as unsaved.
        override nonisolated func accommodatePresentedItemDeletion(completionHandler: @escaping ((any Error)?) -> Void) {
            Task { @MainActor in checkDisk() }
            completionHandler(nil)
        }

        // MARK: Menu

        @objc func zoomIn(_: Any?) { model.map { $0.zoom = ZoomRange.step($0.zoom, by: 1.25) } }
        @objc func zoomOut(_: Any?) { model.map { $0.zoom = ZoomRange.step($0.zoom, by: 0.8) } }
        @objc func zoomToActualSize(_: Any?) { model?.zoom = 1 }
        @objc func exportDrawing(_: Any?) { model?.showsExport = true }
        @objc func reloadData(_: Any?) {
            guard let data = model?.data else { return }
            Task {
                await data.reload()
                if !data.errors.isEmpty { showData(nil) }
            }
        }

        @objc func showData(_: Any?) {
            model?.inspectorTab = .data
            model?.showsInspector = true
        }

        @objc func performObjectAction(_ item: NSMenuItem) { (item.representedObject as? ObjectAction).map { model?.perform($0) } }

        override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
            switch item.action {
            case #selector(performObjectAction): ((item as? NSMenuItem)?.representedObject as? ObjectAction).flatMap { model?.canPerform($0) } ?? false
            case #selector(reloadData): model?.data.links.isEmpty == false && model?.data.isReading == false
            case #selector(exportDrawing): model?.page.objects.isEmpty == false
            default: super.validateUserInterfaceItem(item)
            }
        }
    }
#endif
