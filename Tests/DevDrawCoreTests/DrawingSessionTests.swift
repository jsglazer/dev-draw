@testable import DevDrawCore
import Foundation
import Testing

/// Saving, and changes to the file by others.
struct DrawingSessionTests {
    // MARK: Saving

    @Test func savingClearsTheUnsavedMark() throws {
        let app = try Harness()
        #expect(!app.session.hasUnsavedChanges)
        try app.type("mine")
        #expect(app.session.hasUnsavedChanges)
        #expect(app.save())
        #expect(!app.session.hasUnsavedChanges)
        #expect(app.file.contents() == Harness.version("mine"))
        // The watcher also reports the app's own save.
        #expect(app.look() == .unchanged)
        app.session.undo()
        #expect(app.session.hasUnsavedChanges)
        app.session.redo()
        #expect(!app.session.hasUnsavedChanges)
    }

    @Test func editsDuringASaveStayUnsaved() throws {
        let app = try Harness()
        try app.type("one")
        let request = try #require(app.begin())
        try app.type("two")
        try request.write(to: app.file)
        app.session.endSave(request)
        #expect(app.session.hasUnsavedChanges)
        #expect(app.save())
        #expect(app.file.contents() == Harness.version("two"))
    }

    @Test func aFailedSaveKeepsTheEditsUnsaved() throws {
        let app = try Harness()
        try app.type("mine")
        let request = try #require(app.begin())
        app.session.endSave(request, error: FakeDisk.Refused())
        #expect(app.session.hasUnsavedChanges && app.session.problem == nil)
        #expect(app.save())
    }

    // MARK: Changes from outside

    @Test func aChangeIsLoadedAsOneUndoStep() throws {
        let app = try Harness()
        app.disk.put(app.name, Harness.version("theirs", x: 70))
        #expect(app.look() == .loaded)
        #expect(app.text == "theirs" && app.session.drawing.shape("a")?.x == 70)
        #expect(!app.session.hasUnsavedChanges)
        app.session.undo()
        #expect(app.text == "start" && !app.session.canUndo)
        #expect(app.session.hasUnsavedChanges)
        // Saving the older version again is the user's own choice: the app has read what it replaces.
        #expect(app.save())
        #expect(app.file.contents() == Harness.version("start"))
    }

    @Test func aChangeWithUnsavedEditsWaitsForTheUser() throws {
        let app = try Harness()
        try app.type("mine")
        app.disk.put(app.name, Harness.version("theirs"))
        #expect(app.look() == .needsAttention)
        #expect(app.session.problem == .conflict)
        #expect(app.text == "mine")
        #expect(!app.save(), "autosave pauses")
        #expect(app.file.contents() == Harness.version("theirs"))
    }

    @Test func textStillBeingTypedCountsAsAnEdit() throws {
        let app = try Harness()
        app.disk.put(app.name, Harness.version("theirs"))
        #expect(app.look(isTyping: true) == .needsAttention)
        #expect(app.session.problem == .conflict && app.text == "start")
    }

    @Test func usingTheDiskVersionCanBeUndone() throws {
        let app = try Harness()
        try app.type("mine")
        app.disk.put(app.name, Harness.version("theirs"))
        app.look()
        app.session.useDiskVersion()
        #expect(app.text == "theirs" && app.session.problem == nil && !app.session.hasUnsavedChanges)
        app.session.undo()
        #expect(app.text == "mine" && app.session.hasUnsavedChanges)
        #expect(app.save())
        #expect(app.file.contents() == Harness.version("mine"))
    }

    @Test func keepingMineFirstPutsTheirsAside() throws {
        let app = try Harness()
        try app.type("mine")
        app.disk.put(app.name, Harness.version("theirs"))
        app.look()
        try app.keepMine()
        #expect(app.file.contents() == Harness.version("mine"))
        #expect(app.disk.files["dir/drawing (conflict 2026-12-16 14.03.22).devdraw"] == Harness.version("theirs"))
        #expect(app.disk.written.last?.name == app.name, "the copy comes first")
        #expect(!app.session.hasUnsavedChanges)
    }

    @Test func theCopyGoesToDocumentsIfTheFolderIsClosed() throws {
        let app = try Harness()
        try app.type("mine")
        app.disk.put(app.name, Harness.version("theirs"))
        app.look()
        app.disk.lockedFolders = ["dir"]
        app.disk.files["documents/drawing (conflict 2026-12-16 14.03.22).devdraw"] = [1]
        try app.keepMine()
        #expect(app.disk.files["documents/drawing (conflict 2026-12-16 14.03.22).devdraw"] == [1], "an existing file is left alone")
        #expect(app.disk.files["documents/drawing (conflict 2026-12-16 14.03.22) 2.devdraw"] == Harness.version("theirs"))
    }

    @Test func withoutACopyNothingIsOverwritten() throws {
        let app = try Harness()
        try app.type("mine")
        app.disk.put(app.name, Harness.version("theirs"))
        app.look()
        app.disk.lockedFolders = ["dir", "documents"]
        #expect(throws: FakeDisk.Refused.self) { try app.keepMine() }
        #expect(!app.save())
        #expect(app.file.contents() == Harness.version("theirs") && app.text == "mine" && app.session.problem == .conflict)
    }

    @Test func aThirdVersionDuringKeepMineIsNotOverwritten() throws {
        let app = try Harness()
        try app.type("mine")
        app.disk.put(app.name, Harness.version("theirs"))
        app.look()
        let disk = app.disk, name = app.name
        disk.duringSave = { disk.put(name, Harness.version("third")) }
        try app.keepMine()
        #expect(app.file.contents() == Harness.version("third") && app.session.problem == .conflict && app.text == "mine")
        #expect(app.everExisted(Harness.version("theirs")))
    }

    @Test func aChangeThatLandsDuringASaveIsNotOverwritten() throws {
        let app = try Harness()
        try app.type("mine")
        let disk = app.disk, name = app.name
        disk.duringSave = { disk.put(name, Harness.version("theirs")) }
        #expect(!app.save())
        #expect(app.file.contents() == Harness.version("theirs"))
        #expect(app.session.problem == .conflict && app.text == "mine")
    }

    @Test func aChangeRightAfterASaveIsLoaded() throws {
        let app = try Harness()
        try app.type("mine")
        #expect(app.save())
        app.disk.put(app.name, Harness.version("theirs"))
        #expect(app.look() == .loaded)
        app.session.undo()
        #expect(app.text == "mine")
    }

    /// A read that started before a save must not bring the old version back after it.
    @Test func aReadThatASaveOvertakesIsRepeated() throws {
        let app = try Harness()
        try app.type("mine")
        let old = try #require(app.file.contents())
        let ticket = app.session.beginDiskRead()
        let request = try #require(app.begin())
        #expect(app.endRead(.contents(old), ticket: ticket, isTyping: false) == .readAgain)
        try request.write(to: app.file)
        app.session.endSave(request)
        #expect(app.endRead(.contents(old), ticket: ticket, isTyping: false) == .readAgain)
        #expect(app.text == "mine" && app.look() == .unchanged)
    }

    @Test func goingBackToAnEarlierVersionCanBeUndone() throws {
        let app = try Harness()
        try app.type("mine")
        app.save()
        try app.session.restore(Harness.version("start"))
        #expect(app.text == "start" && app.session.hasUnsavedChanges)
        try app.session.restore(Harness.version("mine"))
        #expect(app.text == "mine" && !app.session.hasUnsavedChanges)
        app.session.undo()
        #expect(app.text == "start")
    }

    @Test func goingBackToTheVersionOnDiskSettlesAConflict() throws {
        let app = try Harness()
        try app.type("mine")
        app.disk.put(app.name, Harness.version("theirs"))
        app.look()
        try app.session.restore(Harness.version("theirs"))
        #expect(app.text == "theirs" && app.session.problem == nil && !app.session.hasUnsavedChanges)
        app.session.undo()
        #expect(app.text == "mine")
    }

    /// The copy must be of the version that is about to be replaced, not of an earlier one.
    @Test func aChangeWhileTheCopyIsSavedKeepsTheConflict() throws {
        let app = try Harness()
        try app.type("mine")
        app.disk.put(app.name, Harness.version("theirs"))
        app.look()
        let copy = try #require(app.session.conflictCopy(of: "drawing", time: "now"))
        app.disk.put(app.name, Harness.version("newer"))
        app.look()
        app.session.didSave(copy)
        #expect(app.session.problem == .conflict)
        #expect(!app.save())
        #expect(app.disk.files[app.name] == Harness.version("newer"))
    }
}
