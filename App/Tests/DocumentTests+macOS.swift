#if os(macOS)
    import AppKit
    @testable import DevDraw
    import DevDrawCore
    import Testing

    /// Real documents on real files in a temporary folder, changed from outside without file coordination, the way Claude Code does it.
    @MainActor
    @Suite(.serialized)
    // swiftlint:disable:next type_body_length
    struct DocumentTests {
        private let folder: TemporaryFolder
        private let url: URL
        private let document: DrawingDocument
        private let model: DocumentModel

        init() async throws {
            folder = try TemporaryFolder()
            url = folder.url.appending(path: "drawing.devdraw")
            try DrawingText.file("start").write(to: url)
            document = try DrawingDocument(contentsOf: url, ofType: "com.jsglazer.dev-draw.drawing")
            NSDocumentController.shared.addDocument(document)
            model = try #require(document.model)
            document.makeWindowControllers()
            // Opening ends with a look at the file. Without this pause, that look could find a change that the app would otherwise have missed.
            try await Task.sleep(for: .milliseconds(300))
        }

        private var text: String? { model.shape("a")?.text }
        private var onDisk: String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }

        private func save(_ operation: NSDocument.SaveOperationType = .saveOperation, to target: URL? = nil) async -> (any Error)? {
            await withCheckedContinuation { continuation in
                document.save(to: target ?? url, ofType: "com.jsglazer.dev-draw.drawing", for: operation) { continuation.resume(returning: $0) }
            }
        }

        private func autosave() async -> (any Error)? {
            await withCheckedContinuation { continuation in
                document.autosave(withImplicitCancellability: true) { continuation.resume(returning: $0) }
            }
        }

        private func finish() {
            document.updateChangeCount(.changeCleared)
            document.close()
        }

        @Test func theNextLaunchShowsADrawingAsItWas() throws {
            defer { finish() }
            (model.zoom, model.showsInspector, model.inspectorTab, model.layersPlace) = (2, false, .library, .hidden)
            let coder = NSKeyedArchiver(requiringSecureCoding: true)
            document.encodeRestorableState(with: coder)
            let next = try DrawingDocument(contentsOf: url, ofType: "com.jsglazer.dev-draw.drawing")
            let state = try NSKeyedUnarchiver(forReadingFrom: coder.encodedData)
            next.restoreState(with: state)
            let shown = try #require(next.model)
            #expect(shown.zoom == 2 && !shown.showsInspector && shown.inspectorTab == .library && shown.layersPlace == .hidden)
        }

        @Test func aRefusedChangeIsNotReportedAsMade() throws {
            defer { finish() }
            var shape = try #require(model.shape("a"))
            shape.x = 1e9
            let before = model.session.drawing
            #expect(!model.perform([.update(.shape(shape))], name: "position"))
            #expect(model.session.drawing == before && model.lastCommand.hasPrefix("Not done"))
        }

        /// Menu commands travel from the first responder of the window to the document, so the page has to be the first responder from the start.
        @Test func theMenuBarReachesThePage() async throws {
            defer { finish() }
            let window = try #require(document.windowControllers.first?.window)
            window.orderFront(nil)
            try await Task.sleep(for: .milliseconds(500))
            let canvas = try #require(window.firstResponder as? CanvasView)
            func send(_ title: String) throws {
                let menus = NSApp.mainMenu?.items.compactMap(\.submenu) ?? []
                let item = try #require(menus.flatMap(\.items).first { $0.title == title }, "\(title)")
                let action = try #require(item.action)
                let target: NSObject = canvas.responds(to: action) ? canvas : document
                #expect(
                    target.responds(to: action) && ((target as? CanvasView)?.validateMenuItem(item) ?? document.validateUserInterfaceItem(item)),
                    "\(title)",
                )
                NSApp.sendAction(action, to: target, from: item)
            }
            try send("Select All")
            #expect(model.selection == Set(model.page.objects.map(\.id)))
            try send("Duplicate Selection")
            try send("Group")
            #expect(model.page.objects.count == 4 && model.page.objects.filter { $0.group != nil }.count == 2)
            try await Task.sleep(for: .milliseconds(300))
            if let view = window.contentView?.superview, let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: picture)
                Attachment.record(Array(picture.representation(using: .png, properties: [:]) ?? Data()), named: "window.png")
            }
            #expect((canvas.enclosingScrollView?.frame.width ?? 0) < (window.contentView?.frame.width ?? 0) - 200, "beside the inspector")
            try send("Export…")
            #expect(model.showsExport)
            try await Task.sleep(for: .milliseconds(500))
            let sheet = try #require(window.attachedSheet)
            window.endSheet(sheet)
        }

        @Test func layersOpenInAWindowThatClosesWithTheDrawing() async throws {
            let window = try #require(document.windowControllers.first?.window)
            window.orderFront(nil)
            model.addLayer()
            #expect(model.layersPlace == .sidebar && model.showsInspector, "they are there from the start")
            try await Task.sleep(for: .milliseconds(400))
            if let view = window.contentView?.superview, let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: picture)
                Attachment.record(Array(picture.representation(using: .png, properties: [:]) ?? Data()), named: "layers.png")
            }
            model.perform(.floatLayers)
            let panel = try #require(document.layersWindow?.panel)
            #expect(panel.isVisible && panel.frame.height > 150)
            panel.close()
            #expect(model.layersPlace == .hidden && document.layersWindow == nil)
            model.perform(.floatLayers)
            let second = try #require(document.layersWindow?.panel)
            finish()
            #expect(!second.isVisible && document.layersWindow == nil)
        }

        @Test func drawingsOpenAsTabsOfOneWindow() async throws {
            let other = folder.url.appending(path: "other.devdraw")
            try DrawingText.file("other").write(to: other)
            let second = try DrawingDocument(contentsOf: other, ofType: "com.jsglazer.dev-draw.drawing")
            NSDocumentController.shared.addDocument(second)
            second.makeWindowControllers()
            document.showWindows()
            let window = try #require(document.windowControllers.first?.window)
            #expect(await eventually { window.isVisible })
            second.showWindows()
            let tab = try #require(second.windowControllers.first?.window)
            #expect(await eventually { window.tabGroup != nil && window.tabGroup === tab.tabGroup })
            #expect(window.tabbedWindows?.contains(tab) == true && window.tabbedWindows?.contains(window) == true)
            // The floating list of layers belongs to one tab.
            document.showWindows()
            model.perform(.floatLayers)
            let panel = try #require(document.layersWindow?.panel)
            NotificationCenter.default.post(name: NSWindow.didBecomeMainNotification, object: tab)
            #expect(!panel.isVisible && model.layersPlace == .floating)
            NotificationCenter.default.post(name: NSWindow.didBecomeMainNotification, object: window)
            #expect(panel.isVisible)
            second.close()
            finish()
        }

        @Test func savingIsInTheHistory() async throws {
            defer { finish() }
            #expect(model.lastCommand == "Open “drawing”")
            model.setText("mine", height: 0, of: "a")
            #expect(await autosave() == nil)
            #expect(model.lastCommand == "Edit Text: a")
            #expect(await save() == nil)
            #expect(model.lastCommand.hasPrefix("Save “drawing” ("))
            let new = folder.url.appending(path: "plan.devdraw")
            let error = await withCheckedContinuation { continuation in document.move(to: new) { continuation.resume(returning: $0) } }
            #expect(error == nil && model.lastCommand == "Rename the File to “plan”")
            try DrawingText.file("outside").write(to: new)
            #expect(await eventually { text == "outside" })
            model.select(["a"])
            #expect(model.lastCommand == "Load Changes from Disk" && SelectionInfo(model).action == "Changed on Disk")
        }

        @Test func aPrintoutFitsAPrintJob() throws {
            defer { finish() }
            let operation = try #require(document.printOperation(for: model.printout(.extents), .fit))
            #expect(operation.jobTitle == "drawing" && operation.pageRange.length == 1)
        }

        @Test func editsAreAutosavedInTheFixedFormat() async {
            defer { finish() }
            model.setText("mine", height: 0, of: "a")
            #expect(document.isDocumentEdited && document.hasUnautosavedChanges)
            #expect(await autosave() == nil)
            #expect(onDisk
                .contains("\n        {\"id\": \"a\", \"type\": \"rectangle\", \"x\": 100, \"y\": 100, \"width\": 200, \"height\": 80, \"text\": \"mine\"},\n"))
            #expect(!document.isDocumentEdited)
            #expect(folder.names == ["drawing.devdraw"])
            model.undo()
            #expect(text == "start" && document.isDocumentEdited)
        }

        @Test func anOutsideChangeIsLoadedByItself() async throws {
            defer { finish() }
            try DrawingText.file("written in place").write(to: url)
            #expect(await eventually { text == "written in place" })
            try DrawingText.file("replaced").write(to: url, options: .atomic)
            #expect(await eventually { text == "replaced" })
            try DrawingText.file("replaced again").write(to: url, options: .atomic)
            #expect(await eventually { text == "replaced again" })
            #expect(!document.isDocumentEdited)
            model.undo()
            #expect(text == "replaced")
            // The app can still save over what it has read.
            #expect(await save() == nil)
            #expect(onDisk.contains("\"replaced\""))
        }

        @Test func anOutsideChangeWithUnsavedEditsAsks() async throws {
            defer { finish() }
            model.setText("mine", height: 0, of: "a")
            try DrawingText.file("theirs").write(to: url, options: .atomic)
            #expect(await eventually { model.session.problem == .conflict })
            #expect(await autosave() != nil)
            #expect(await save() != nil)
            #expect(onDisk.contains("theirs") && text == "mine")
            model.useDiskVersion()
            #expect(text == "theirs" && !document.isDocumentEdited)
            model.undo()
            #expect(text == "mine")
        }

        @Test func savingBeforeTheChangeWasNoticedIsRefused() async throws {
            defer { finish() }
            model.setText("mine", height: 0, of: "a")
            try DrawingText.file("theirs").write(to: url, options: .atomic)
            #expect(await save() != nil)
            #expect(onDisk.contains("theirs") && text == "mine")
            #expect(await eventually { model.session.problem == .conflict })
        }

        /// The comparison with the version on disk must happen inside the coordinated write.
        @Test func aSaveWaitsForOthersAndThenChecks() async {
            defer { finish() }
            await holdThenChange(url, to: DrawingText.file("theirs"))
            model.setText("mine", height: 0, of: "a")
            #expect(await save() != nil)
            #expect(onDisk.contains("theirs") && text == "mine")
            #expect(await eventually { model.session.problem == .conflict })
        }

        @Test func keepMineSavesACopyFirst() async throws {
            defer { finish() }
            model.setText("mine", height: 0, of: "a")
            let theirs = DrawingText.file("theirs")
            try theirs.write(to: url, options: .atomic)
            #expect(await eventually { model.session.problem == .conflict })
            model.keepMine()
            #expect(await eventually { onDisk.contains("mine") })
            let copy = try #require(folder.names.first { $0.hasPrefix("drawing (conflict ") })
            #expect(try Data(contentsOf: folder.url.appending(path: copy)) == theirs)
            #expect(model.message == .copySaved(folder.url.appending(path: copy)))
            #expect(await eventually { !document.isDocumentEdited })
        }

        @Test func anInvalidFileLeavesTheDrawingOpen() async throws {
            defer { finish() }
            try DrawingText.file("$\\beta$").write(to: url) // a single backslash in the file
            #expect(await eventually { if case .invalid = model.session.problem { true } else { false } })
            #expect(text == "start")
            try DrawingText.file("$\\\\beta$").write(to: url)
            #expect(await eventually { text == "$\\beta$" })
            #expect(model.session.problem == nil)
        }

        @Test func aDeletedFileIsReportedAndCanBeSavedAgain() async throws {
            defer { finish() }
            try FileManager.default.removeItem(at: url)
            #expect(await eventually { model.session.problem == .missing })
            #expect(await autosave() != nil)
            #expect(folder.names == [] && text == "start")
            model.host?.saveNow()
            #expect(await eventually { onDisk.contains("start") })
            #expect(model.session.problem == nil)
        }

        @Test func aRenamedFileIsFollowed() async {
            defer { finish() }
            let renamed = folder.url.appending(path: "renamed.devdraw")
            var error: NSError?
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forMoving, writingItemAt: renamed, options: .forReplacing, error: &error) { old, new in
                try? FileManager.default.moveItem(at: old, to: new)
            }
            #expect(error == nil)
            #expect(await eventually { document.fileURL?.lastPathComponent == "renamed.devdraw" })
            #expect(model.session.problem == nil)
            model.setText("mine", height: 0, of: "a")
            let failure = await autosave()
            #expect(failure == nil, "\(String(describing: failure as NSError?))")
            #expect(folder.names == ["renamed.devdraw"])
        }

        @Test func anOpenLabelSurvivesChangesElsewhere() async throws {
            defer { finish() }
            model.beginEditing("b")
            try DrawingText.file("theirs").write(to: url, options: .atomic)
            #expect(await eventually { text == "theirs" })
            #expect(model.editingID == "b")
            try Data(String(decoding: DrawingText.file("theirs"), as: UTF8.self).replacing("other", with: "changed").utf8).write(to: url)
            #expect(await eventually { model.shape("b")?.text == "changed" })
            #expect(model.editingID == nil)
        }

        /// What AppKit does for Revert Changes and for File > Revert To.
        @Test func revertingIsOneUndoStep() throws {
            defer { finish() }
            model.setText("mine", height: 0, of: "a")
            try document.revert(toContentsOf: url, ofType: "com.jsglazer.dev-draw.drawing")
            #expect(text == "start" && !document.isDocumentEdited)
            model.undo()
            #expect(text == "mine" && document.isDocumentEdited)
        }

        @Test func aNewDrawingIsSavedToTheChosenFile() async throws {
            defer { finish() }
            let new = try DrawingDocument(type: "com.jsglazer.dev-draw.drawing")
            let target = folder.url.appending(path: "new.devdraw")
            #expect(!new.isDocumentEdited)
            let error = await withCheckedContinuation { continuation in
                new.save(to: target, ofType: "com.jsglazer.dev-draw.drawing", for: .saveAsOperation) { continuation.resume(returning: $0) }
            }
            #expect(error == nil && new.fileURL?.lastPathComponent == "new.devdraw")
            #expect(try DrawingReader.read(Array(Data(contentsOf: target))).drawing == .blank)
            new.close()
        }

        @Test func aDamagedFileSaysWhatIsWrong() throws {
            defer { finish() }
            let bad = folder.url.appending(path: "bad.devdraw")
            try DrawingText.file("$\\frac{a}{b}$").write(to: bad)
            let error = #expect(throws: (any Error).self) { try DrawingDocument(contentsOf: bad, ofType: "com.jsglazer.dev-draw.drawing") }
            #expect((error as? DrawingError)?.recoverySuggestion?.contains("write \\\\frac") == true)
        }
    }
#endif
