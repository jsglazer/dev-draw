#if os(macOS)
    import AppKit
    import DevDrawCore
    import SwiftUI

    /// A drawing on the Mac. `NSDocument` gives windows, autosave, recent files and renaming; `DrawingSession` decides what may be loaded and saved.
    @objc(DrawingDocument)
    final class DrawingDocument: NSDocument, DocumentHost {
        private(set) var model: DocumentModel?
        private var watcher: DiskWatcher?
        private(set) var layersWindow: LayersWindow?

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
            // Drawings open as tabs of one window. Dragging a tab out makes it a window again.
            window.tabbingMode = .preferred
            window.tabbingIdentifier = "drawing"
            let controller = NSWindowController(window: window)
            controller.shouldCascadeWindows = true
            addWindowController(controller)
            model.note(fileURL == nil ? "New Drawing" : "Open “\(drawingName)”")
            followView()
        }

        // MARK: The next launch

        /// AppKit brings back the drawings, tabs and windows. This adds how each drawing was shown.
        private enum ViewKey { static let zoom = "zoom", inspector = "inspector", tab = "inspectorTab", layers = "layers" }
        private static let tabs: [InspectorTab] = [.style, .data, .library]
        private static let layersPlaces: [LayersPlace] = [.hidden, .sidebar, .floating]

        /// Has the state written again whenever the view changes, from now on.
        private func followView() {
            guard let model else { return }
            withObservationTracking {
                _ = (model.zoom, model.showsInspector, model.inspectorTab, model.layersPlace)
            } onChange: { [weak self] in
                Task { @MainActor in
                    self?.invalidateRestorableState()
                    self?.followView()
                }
            }
        }

        override func encodeRestorableState(with coder: NSCoder) {
            super.encodeRestorableState(with: coder)
            guard let model else { return }
            coder.encode(Double(model.zoom), forKey: ViewKey.zoom)
            coder.encode(model.showsInspector, forKey: ViewKey.inspector)
            coder.encode(Self.tabs.firstIndex(of: model.inspectorTab) ?? 0, forKey: ViewKey.tab)
            coder.encode(Self.layersPlaces.firstIndex(of: model.layersPlace) ?? 1, forKey: ViewKey.layers)
        }

        override func restoreState(with coder: NSCoder) {
            super.restoreState(with: coder)
            guard let model, coder.containsValue(forKey: ViewKey.zoom) else { return }
            model.zoom = ZoomRange.step(coder.decodeDouble(forKey: ViewKey.zoom), by: 1)
            model.showsInspector = coder.decodeBool(forKey: ViewKey.inspector)
            let tab = coder.decodeInteger(forKey: ViewKey.tab), place = coder.decodeInteger(forKey: ViewKey.layers)
            if Self.tabs.indices.contains(tab) { model.inspectorTab = Self.tabs[tab] }
            if Self.layersPlaces.indices.contains(place) { model.layersPlace = Self.layersPlaces[place] }
        }

        // MARK: DocumentHost

        var drawingName: String { fileURL?.deletingPathExtension().lastPathComponent ?? displayName }
        var drawingURL: URL? { fileURL }

        func layersPlaceDidChange() {
            guard let model else { return }
            if model.layersPlace == .floating {
                let window = LayersWindow(model: model, document: self)
                layersWindow = window
                window.show(beside: windowControllers.first?.window)
            } else {
                let window = layersWindow
                layersWindow = nil
                window?.panel.close()
            }
        }

        override func close() {
            model?.layersPlace = .hidden
            super.close()
        }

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
                self?.model?.noteSave(isExplicit: operation == .saveOperation || operation == .saveAsOperation, error: error)
                // Watches the new file. After an error it finds out what is on disk now: AppKit refuses some saves before they get to `write`.
                self?.checkDisk()
                completionHandler(error)
            }
        }

        override func move(to url: URL, completionHandler: (((any Error)?) -> Void)? = nil) {
            let old = fileURL
            super.move(to: url) { [weak self] error in
                if error == nil, let self, let old, let new = fileURL, new != old {
                    let isRenamed = new.deletingLastPathComponent().standardizedFileURL == old.deletingLastPathComponent().standardizedFileURL
                    model?.note(isRenamed ? "Rename the File to “\(drawingName)”" : "Move the File to “\(new.deletingLastPathComponent().lastPathComponent)”")
                }
                completionHandler?(error)
            }
        }

        override func duplicate() throws -> NSDocument {
            let copy = try super.duplicate()
            model?.note("Duplicate the File")
            return copy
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

        @objc func performCommand(_ item: NSMenuItem) { (item.representedObject as? AppCommand).map { model?.perform($0) } }

        override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
            guard item.action == #selector(performCommand) else { return super.validateUserInterfaceItem(item) }
            let command = (item as? NSMenuItem)?.representedObject as? AppCommand
            // The menu shows which tool is in use.
            if let command, let isOn = isOn(command) { (item as? NSMenuItem)?.state = isOn ? .on : .off }
            return command.flatMap { model?.canPerform($0) } ?? false
        }

        /// Nil for a command that is not something to switch on.
        private func isOn(_ command: AppCommand) -> Bool? {
            guard let model else { return nil }
            return switch command {
            case let .tool(tool): model.tool == tool
            case .toggleGrid: model.preferences.usesGrid
            case .showInspector: model.showsInspector
            case .showLayers: model.layersPlace == .floating || (model.layersPlace == .sidebar && model.showsInspector)
            case .floatLayers: model.layersPlace == .floating
            default: nil
            }
        }
    }
#endif
