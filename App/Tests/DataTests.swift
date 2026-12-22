@testable import DevDraw
import DevDrawCore
import DevDrawRender
import Foundation
import Synchronization
import Testing

/// A document that is a file somewhere, without a window.
@MainActor
private final class FakeHost: DocumentHost {
    var drawingName = "drawing"
    var drawingURL: URL?
    func sessionDidChange() {}
    func saveNow() {}
    func layersPlaceDidChange() {}
    func printPDF(_: Data, _: PrintScale) {}
}

/// Linked data on real files in a temporary folder. Only the bookmarks are replaced, because the system gives them to files that a person picked.
@MainActor
struct DataTests {
    /// What the fake system does when it is asked about a bookmark, which is simply the path.
    private final class System: Sendable {
        let refuses = Mutex(false)
        let moved = Mutex<[String: String]>([:])

        var bookmarks: Bookmarks {
            Bookmarks(make: { Data($0.path.utf8) }, resolve: { [self] data in
                if refuses.withLock({ $0 }) { throw CocoaError(.fileNoSuchFile) }
                let path = String(decoding: data, as: UTF8.self)
                let new = moved.withLock { $0[path] }
                return (URL(fileURLWithPath: new ?? path), new != nil)
            })
        }
    }

    private let folder: TemporaryFolder
    private let system = System()
    private let host = FakeHost()
    private let access: DataAccess
    private let model: DocumentModel
    private var data: LinkedData { model.data }

    init() throws {
        folder = try TemporaryFolder()
        access = DataAccess(defaults: nil, bookmarks: system.bookmarks)
        model = try DocumentModel(session: DrawingSession(Array(DrawingText.file("n = %m.n%"))), access: access)
        for name in ["data", "drawings"] { try FileManager.default.createDirectory(at: url(name), withIntermediateDirectories: true) }
        host.drawingURL = url("drawings/drawing.devdraw")
        try Data().write(to: url("drawings/drawing.devdraw"))
        model.host = host
        try write("{\"n\": 0.50, \"rows\": [{\"a\": 1}, {\"a\": 2}]}")
    }

    private func url(_ path: String) -> URL { folder.url.appending(path: path) }
    private func write(_ text: String, to path: String = "data/m.json") throws { try Data(text.utf8).write(to: url(path)) }
    private func value(_ key: String = "m.n") -> String? { model.variables.value(of: key) }

    @Test func linkingAFileStoresARelativePathAndItsValues() async {
        #expect(await data.link(url("data/m.json"), as: "m") == nil)
        #expect(data.links.map(\.path) == ["../data/m.json"])
        #expect(value() == "0.50")
        #expect(access.items.map(\.name) == ["m.json"])
        model.undo()
        #expect(data.links.isEmpty && value() == nil)
        model.redo()
        #expect(value() == "0.50")
    }

    @Test func aReloadTakesNewValuesInOneUndoStep() async throws {
        _ = await data.link(url("data/m.json"), as: "m")
        try write("{\"n\": 7}")
        #expect(value() == "0.50", "nothing is read before the user asks")
        await data.reload()
        #expect(value() == "7" && data.errors.isEmpty)
        model.undo()
        #expect(value() == "0.50")
    }

    /// An unreachable file, expired access and a folder that was never allowed.
    @Test(arguments: ["gone", "expired", "refused"])
    func aFailedReloadKeepsTheValuesAndSaysWhy(reason: String) async throws {
        _ = await data.link(url("data/m.json"), as: "m")
        let before = model.session.drawing
        switch reason {
        case "gone": try FileManager.default.removeItem(at: url("data/m.json"))
        case "expired": system.refuses.withLock { $0 = true }
        default: access.items.forEach(access.remove)
        }
        await data.reload()
        #expect(model.session.drawing == before)
        #expect(value() == "0.50" && data.isOutdated("m.n") && !data.isOutdated("other.n"))
        let words = ["gone": "moved or deleted", "expired": "expired", "refused": "no access"]
        #expect(data.errors["m"]?.contains(words[reason] ?? "?") == true, "\(data.errors)")
        #expect(model.inspectorTab == .data)

        // Allowing the folder is enough to go on, without linking again.
        system.refuses.withLock { $0 = false }
        try write("{\"n\": 8}")
        #expect(await data.allowFolder(url("data")) == nil)
        #expect(value() == "8" && !data.isOutdated("m.n"))
    }

    @Test func aFileThatCannotBeUsedIsNotLinked() async throws {
        try write("{", to: "data/bad.json")
        try write("x", to: "data/note.txt")
        #expect(await data.link(url("data/bad.json"), as: "m")?.contains("Line 1") == true)
        #expect(await data.link(url("data/note.txt"), as: "m")?.contains(".csv, .json and .jsonc") == true)
        #expect(await data.link(url("data/m.json"), as: "page")?.contains("reserved") == true)
        #expect(data.links.isEmpty && access.items.isEmpty && !model.session.canUndo)
        host.drawingURL = nil
        #expect(await data.link(url("data/m.json"), as: "m")?.contains("Save the drawing first") == true)
    }

    @Test func aFolderThatWasMovedIsFoundAgain() async throws {
        try access.add(url("data"), isFolder: true)
        try FileManager.default.moveItem(at: url("data"), to: url("moved"))
        let old = try #require(access.items.first?.path), moved = url("moved").path
        system.moved.withLock { $0 = [url("data").path: moved] }
        let result = await access.read([DataLink(alias: "m", path: "../moved/m.json")], for: host.drawingURL)
        #expect((try? result["m"]?.get())?.contains("0.50") == true)
        #expect(access.items.map(\.name) == ["moved"] && access.items.first?.path != old)
    }

    /// Many programs rename the old file before they write the new one. The bookmark then leads to the old one.
    @Test func aFileThatWasRenamedAndWrittenAgainIsRead() async throws {
        _ = await data.link(url("data/m.json"), as: "m")
        try FileManager.default.moveItem(at: url("data/m.json"), to: url("data/old.json"))
        system.moved.withLock { $0[url("data/m.json").path] = url("data/old.json").path }
        await data.reload()
        #expect(data.errors["m"]?.contains("moved or deleted") == true, "\(data.errors)")
        #expect(access.items.map(\.name) == ["m.json"], "the permission stays with the name that is linked")
        // Later, the new file is there.
        try write("{\"n\": 9}")
        system.moved.withLock { $0 = [:] }
        await data.reload()
        #expect(value() == "9" && data.errors.isEmpty)
    }

    @Test func linkingAnotherFileReadsTheOnesWithAWarningAgain() async throws {
        _ = await data.link(url("data/m.json"), as: "m")
        try write("{\"k\": 1}", to: "data/other.json")
        try FileManager.default.removeItem(at: url("data/m.json"))
        await data.reload()
        #expect(data.errors["m"] != nil && data.needsAccess.isEmpty == (data.errors["m"]?.contains("access") != true))
        try write("{\"n\": 5}")
        let before = model.session.drawing
        #expect(await data.link(url("data/other.json"), as: "o") == nil)
        #expect(value() == "5" && data.errors.isEmpty && data.links.map(\.alias) == ["m", "o"])
        model.undo()
        #expect(model.session.drawing == before, "it is one step")
    }

    @Test func givingAccessKeepsTheLink() async throws {
        _ = await data.link(url("data/m.json"), as: "m")
        let link = data.links
        access.items.forEach(access.remove)
        await data.reload()
        #expect(data.needsAccess == ["m"])
        try write("{\"n\": 5}", to: "data/other.json")
        #expect(await data.giveAccess(to: url("data/other.json"), for: "m")?.contains("m.json") == true)
        #expect(data.links == link && data.needsAccess == ["m"], "another file is refused")
        #expect(await data.giveAccess(to: url("data/m.json"), for: "m") == nil)
        #expect(data.links == link && data.needsAccess.isEmpty && data.errors.isEmpty)
    }

    @Test func aFileThatIsLinkedAlreadyIsRecognised() async throws {
        _ = await data.link(url("data/m.json"), as: "m")
        try write("{}", to: "data/other.json")
        #expect(data.existingLink(to: url("data/m.json"))?.alias == "m" && data.existingLink(to: url("data/other.json")) == nil)
        #expect(data.existingLink(to: url("data/m.json"), except: "m") == nil)
    }

    @Test func aSymbolicLinkDoesNotLeadOutOfTheFolder() async throws {
        try write("{\"n\": \"secret\"}", to: "secret.json")
        try FileManager.default.createSymbolicLink(at: url("data/link.json"), withDestinationURL: url("secret.json"))
        try access.add(url("data"), isFolder: true)
        let result = await access.read([DataLink(alias: "m", path: "../data/link.json")], for: host.drawingURL)
        #expect(result["m"] == .failure(.notGranted))
    }

    @Test func accessIsRememberedOnTheDevice() throws {
        let name = "devdraw-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try DataAccess(defaults: defaults, bookmarks: system.bookmarks).add(url("data"), isFolder: true)
        #expect(DataAccess(defaults: defaults, bookmarks: system.bookmarks).items.map(\.name) == ["data"])
    }

    @Test func aReloadDoesNotUndoWhatHappenedInTheMeantime() async throws {
        _ = await data.link(url("data/m.json"), as: "m")
        try write("{\"n\": 9}")
        async let reload: Void = data.reload()
        while !data.isReading { await Task.yield() }
        data.remove("m")
        await reload
        #expect(data.links.isEmpty && data.errors.isEmpty)
    }

    @Test func queriesAreSavedWithTheirValue() async throws {
        _ = await data.link(url("data/m.json"), as: "m")
        let source = try await data.source(for: "m").get()
        data.save(DataQuery(name: "all", table: "rows", query: "a SORT a DESC"), alias: "m", replacing: nil, source: source)
        #expect(value("m.all") == "2, 1")
        data.removeQuery("all", alias: "m")
        #expect(value("m.all") == nil && value() == "0.50")
    }

    @Test func insertingAVariable() async {
        _ = await data.link(url("data/m.json"), as: "m")
        model.insertVariable("m.n")
        #expect(model.page.objects.count == 3 && model.page.objects.last?.label.text == "%m.n%")
        model.select(["a"])
        model.insertVariable("m.n")
        #expect(model.shape("a")?.text == "n = %m.n% %m.n%")
        model.insertIntoLabel = { $0 == "%m.n%" }
        model.insertVariable("m.n")
        #expect(model.shape("a")?.text == "n = %m.n% %m.n%")
    }

    @Test func anOpenLabelFollowsTheValues() throws {
        func values(_ text: String) throws -> LabelVariables {
            let file = #"{"format": "devdraw", "version": 1, "data": [{"alias": "m", "path": "m.json", "values": {"n": "\#(text)"}}], "pages": [{"id": "p"}]}"#
            return try #require(DrawingReader.read(Array(file.utf8)).drawing).variables
        }
        let editor = try LabelEditor(source: "n %m.n% end", variables: values("1"), style: LabelStyle(), width: 200)
        let view = LabelTextView(editor: editor, cursorColor: .black)
        func shown() -> String { editor.system.contentStorage.textStorage?.string ?? "" }
        view.displaySelection = 7 ..< 7
        #expect(shown() == "n 1 end")
        try editor.setVariables(values("12345"))
        #expect(shown() == "n 12345 end")
        #expect(editor.session.source == "n %m.n% end")
        #expect(view.displaySelection == 11 ..< 11)
    }
}
