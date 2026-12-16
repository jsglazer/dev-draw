@testable import DevDrawCore
import Foundation
import Testing

/// Unreadable, replaced, renamed and deleted files, new drawings, and everything in random order.
struct SessionProblemTests {
    // MARK: Content that cannot be read

    @Test func aHalfWrittenFileIsWaitedFor() throws {
        let app = try Harness()
        let new = Harness.version("theirs")
        for length in [0, 1, new.count / 2, new.count - 4] {
            app.disk.put(app.name, Array(new.prefix(length)))
            #expect(app.look() == .needsAttention)
            guard case .invalid = app.session.problem else { Issue.record("\(length)"); return }
            #expect(app.text == "start" && !app.save())
        }
        app.disk.put(app.name, new)
        #expect(app.look() == .loaded)
        #expect(app.text == "theirs" && app.session.problem == nil)
        app.session.undo()
        #expect(app.text == "start", "the failed attempts left no undo steps")
    }

    @Test func invalidContentIsNeverOverwrittenWithoutACopy() throws {
        let app = try Harness()
        let invalid = Make.file(Make.box("a", #""text": "$\frac{a}{b}$""#))
        app.disk.put(app.name, invalid)
        app.look()
        guard case let .invalid(issues) = app.session.problem else { Issue.record("no problem"); return }
        #expect(issues.first?.objectID == "a")
        try app.type("mine")
        #expect(!app.save())
        app.session.useDiskVersion()
        #expect(app.text == "mine", "there is nothing usable to load")
        try app.keepMine()
        #expect(app.file.contents() == Harness.version("mine") && app.everExisted(invalid))
    }

    @Test func aBadEquationDoesNotStopAReload() throws {
        let app = try Harness()
        app.disk.put(app.name, Harness.version("$\\\\frac{a$"))
        #expect(app.look() == .loaded)
    }

    // MARK: Replacing, renaming and deleting

    @Test func anAtomicReplacementWithTheSameContentChangesNothing() throws {
        let app = try Harness()
        try app.type("mine")
        app.disk.files[app.name] = nil
        app.disk.put(app.name, Harness.version("start"))
        #expect(app.look() == .unchanged)
        #expect(app.save())
    }

    @Test func theSameDrawingWithOtherSpacingIsNoConflict() throws {
        let app = try Harness()
        try app.type("same")
        let spaced = Make.file(Make.box("a", "\"text\": \"same\""))
        app.disk.put(app.name, spaced)
        #expect(app.look() == .loaded)
        #expect(app.session.problem == nil && !app.session.hasUnsavedChanges)
        app.session.undo()
        #expect(app.text == "start", "the reload itself was no step")
    }

    @Test func savesFollowARenamedFile() throws {
        let app = try Harness()
        try app.type("mine")
        app.disk.files["dir/renamed.devdraw"] = app.disk.files.removeValue(forKey: app.name)
        app.name = "dir/renamed.devdraw"
        #expect(app.look() == .unchanged)
        #expect(app.save())
        #expect(app.disk.files == ["dir/renamed.devdraw": Harness.version("mine")])
    }

    @Test func aDeletedFileIsOnlyRecreatedByAnExplicitSave() throws {
        let app = try Harness()
        app.disk.files[app.name] = nil
        #expect(app.look() == .needsAttention)
        #expect(app.session.problem == .missing && app.session.hasUnsavedChanges && app.text == "start")
        #expect(app.save())
        #expect(app.file.contents() == Harness.version("start") && app.session.problem == nil)
    }

    @Test func aDeletedFileThatCameBackIsNotOverwritten() throws {
        let app = try Harness()
        try app.type("mine")
        app.disk.files[app.name] = nil
        app.look()
        app.disk.put(app.name, Harness.version("theirs"))
        #expect(!app.save())
        #expect(app.session.problem == .conflict && app.file.contents() == Harness.version("theirs"))
    }

    @Test func aFileDeletedDuringASaveIsReported() throws {
        let app = try Harness()
        try app.type("mine")
        let disk = app.disk, name = app.name
        disk.duringSave = { disk.files[name] = nil }
        #expect(!app.save())
        #expect(app.session.problem == .missing && app.text == "mine")
    }

    // MARK: New drawings

    @Test func aNewDrawingIsSavedWhereTheUserPicked() throws {
        let disk = FakeDisk()
        disk.files["new"] = [1, 2, 3] // the save panel has asked about replacing it
        var session = try DrawingSession(Harness.version("start"), isNew: true)
        #expect(!session.hasUnsavedChanges)
        let outcome = session.endDiskRead(.missing, ticket: session.beginDiskRead(), isTyping: false)
        #expect(outcome == .unchanged)
        let first = session.beginSave(.toNewFile)
        let request = try #require(first)
        try request.write(to: FakeFile(disk: disk, name: "new"))
        session.endSave(request)
        #expect(disk.files["new"] == Harness.version("start"))
        let next = session.beginSave(.inPlace)
        #expect(next?.expected == .contents(Harness.version("start")))
    }

    @Test func anUnreadableFileIsNotOpened() {
        let error = #expect(throws: UnreadableDrawingError.self) { try DrawingSession(Array("{}".utf8)) }
        #expect(error?.issues.count == 1)
    }

    /// Random interleavings of everything that can happen. Whatever the order, every version is on disk, in the app, or one undo away.
    @Test(arguments: UInt64(1) ... 60)
    func noVersionIsEverLost(seed: UInt64) throws {
        var random = SeededGenerator(state: seed)
        let app = try Harness()
        let disk = app.disk, name = app.name
        var theirs: [UInt8]?
        for number in 0 ..< 80 {
            switch Int.random(in: 0 ..< 8, using: &random) {
            case 0, 1: try app.type("mine \(number)")
            case 2:
                // Someone else only ever replaces a version that the app has seen or that is their own.
                app.look()
                theirs = Harness.version("theirs \(number)")
                disk.put(name, theirs ?? [])
            case 3:
                app.look()
                let version = Harness.version("during \(number)")
                disk.duringSave = { disk.put(name, version) }
                if app.save() { Issue.record("overwrote \(number)") }
                disk.duringSave = nil
            case 4: app.save()
            case 5: app.look()
            case 6: app.session.useDiskVersion()
            default: if case .conflict = app.session.problem { try app.keepMine() }
            }
            try checkSave(app, theirs: theirs)
        }
    }

    /// Saves, and checks that a version that gets replaced on the way had been seen.
    private func checkSave(_ app: Harness, theirs: [UInt8]?) throws {
        // The version on disk right now may only ever be replaced by a save that has seen it.
        let onDisk = try #require(app.disk.files[app.name])
        let before = app.text
        if let request = app.session.beginSave(.inPlace) {
            var replaced = false
            do { try request.write(to: app.file); replaced = true; app.session.endSave(request) } catch { app.session.endSave(request, error: error) }
            #expect(app.text == before)
            if replaced, onDisk != request.bytes, onDisk == theirs {
                // It was loaded before it was replaced, so undo still reaches it.
                var copy = app.session
                var found = app.disk.files.values.contains(onDisk)
                while copy.canUndo, !found { copy.undo(); found = DrawingWriter.write(copy.drawing) == onDisk }
                #expect(found, "lost \(String(decoding: onDisk, as: UTF8.self))")
            }
        }
    }
}
