#if os(iOS)
    @testable import DevDraw
    import DevDrawCore
    import Testing
    import UIKit

    /// Real documents on real files in a temporary folder, changed from outside.
    @MainActor
    @Suite(.serialized)
    struct DocumentTests {
        private let folder: TemporaryFolder
        private let url: URL
        private let document: DrawingDocument
        private let model: DocumentModel

        init() async throws {
            folder = try TemporaryFolder()
            url = folder.url.appending(path: "drawing.devdraw")
            try DrawingText.file("start").write(to: url)
            document = DrawingDocument(fileURL: url)
            #expect(await document.openFile())
            model = try #require(document.model)
        }

        private var text: String? { model.shape("a")?.text }
        private var onDisk: String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }

        private func autosave() async -> Bool {
            await withCheckedContinuation { continuation in document.autosave { continuation.resume(returning: $0) } }
        }

        private func save() async -> Bool {
            await withCheckedContinuation { continuation in document.save(to: url, for: .forOverwriting) { continuation.resume(returning: $0) } }
        }

        private func finish() async {
            document.updateChangeCount(.cleared)
            _ = await document.closeFile()
        }

        @Test func editsAreAutosavedInTheFixedFormat() async {
            #expect(!document.hasUnsavedChanges)
            model.setText("mine", height: 0, of: "a")
            #expect(document.hasUnsavedChanges)
            #expect(await autosave())
            #expect(onDisk
                .contains("\n        {\"id\": \"a\", \"type\": \"rectangle\", \"x\": 100, \"y\": 100, \"width\": 200, \"height\": 80, \"text\": \"mine\"},\n"))
            #expect(!document.hasUnsavedChanges)
            #expect(folder.names == ["drawing.devdraw"])
            await finish()
        }

        @Test func closingSaves() async {
            model.setText("mine", height: 0, of: "a")
            #expect(await document.closeFile())
            #expect(onDisk.contains("mine"))
        }

        @Test func anOutsideChangeIsLoadedByItself() async throws {
            try DrawingText.file("written in place").write(to: url)
            #expect(await eventually { text == "written in place" })
            try DrawingText.file("replaced").write(to: url, options: .atomic)
            #expect(await eventually { text == "replaced" })
            try DrawingText.file("replaced again").write(to: url, options: .atomic)
            #expect(await eventually { text == "replaced again" })
            #expect(!document.hasUnsavedChanges)
            model.undo()
            #expect(text == "replaced" && document.hasUnsavedChanges)
            #expect(await save())
            #expect(onDisk.contains("\"replaced\""))
            await finish()
        }

        @Test func anOutsideChangeWithUnsavedEditsAsks() async throws {
            model.setText("mine", height: 0, of: "a")
            try DrawingText.file("theirs").write(to: url, options: .atomic)
            #expect(await eventually { model.session.problem == .conflict })
            #expect(await !autosave())
            #expect(await !save())
            #expect(onDisk.contains("theirs") && text == "mine")
            model.useDiskVersion()
            #expect(text == "theirs" && !document.hasUnsavedChanges)
            model.undo()
            #expect(text == "mine")
            await finish()
        }

        /// The comparison with the version on disk must happen inside the coordinated write.
        @Test func aSaveWaitsForOthersAndThenChecks() async {
            await holdThenChange(url, to: DrawingText.file("theirs"))
            model.setText("mine", height: 0, of: "a")
            #expect(await !save())
            #expect(onDisk.contains("theirs") && text == "mine")
            #expect(await eventually { model.session.problem == .conflict })
            await finish()
        }

        @Test func keepMineSavesACopyFirst() async throws {
            model.setText("mine", height: 0, of: "a")
            let theirs = DrawingText.file("theirs")
            try theirs.write(to: url, options: .atomic)
            #expect(await eventually { model.session.problem == .conflict })
            model.keepMine()
            #expect(await eventually { onDisk.contains("mine") })
            let copy = try #require(folder.names.first { $0.hasPrefix("drawing (conflict ") })
            #expect(try Data(contentsOf: folder.url.appending(path: copy)) == theirs)
            #expect(await eventually { !document.hasUnsavedChanges })
            await finish()
        }

        @Test func anInvalidFileLeavesTheDrawingOpen() async throws {
            try DrawingText.file("$\\beta$").write(to: url) // a single backslash in the file
            #expect(await eventually { if case .invalid = model.session.problem { true } else { false } })
            #expect(text == "start")
            try DrawingText.file("$\\\\beta$").write(to: url)
            #expect(await eventually { text == "$\\beta$" })
            #expect(model.session.problem == nil)
            await finish()
        }

        @Test func aDeletedFileIsReportedAndCanBeSavedAgain() async throws {
            try FileManager.default.removeItem(at: url)
            #expect(await eventually { model.session.problem == .missing })
            #expect(await !autosave())
            #expect(folder.names == [] && text == "start")
            model.host?.saveNow()
            #expect(await eventually { onDisk.contains("start") })
            // The file is there a moment before the app hears that it was saved.
            #expect(await eventually { model.session.problem == nil })
            await finish()
        }

        @Test func aRenamedFileIsFollowed() async {
            let renamed = folder.url.appending(path: "renamed.devdraw")
            let old = url
            await Task.detached {
                let coordinator = NSFileCoordinator()
                coordinator.coordinate(writingItemAt: old, options: .forMoving, writingItemAt: renamed, options: .forReplacing, error: nil) { old, new in
                    try? FileManager.default.moveItem(at: old, to: new)
                    coordinator.item(at: old, didMoveTo: new)
                }
            }.value
            #expect(await eventually { document.fileURL.lastPathComponent == "renamed.devdraw" })
            #expect(await eventually { model.session.problem == nil })
            model.setText("mine", height: 0, of: "a")
            #expect(await autosave())
            #expect(folder.names == ["renamed.devdraw"])
            await finish()
        }

        @Test func aDamagedFileSaysWhatIsWrong() async throws {
            let bad = folder.url.appending(path: "bad.devdraw")
            try DrawingText.file("$\\frac{a}{b}$").write(to: bad)
            let damaged = DrawingDocument(fileURL: bad)
            #expect(await !damaged.openFile())
            #expect((damaged.lastError as? DrawingError)?.recoverySuggestion?.contains("write \\\\frac") == true)
            await finish()
        }
    }
#endif
