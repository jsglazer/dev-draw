import CoreGraphics
@testable import DevDraw
import DevDrawCore
import Foundation
import Testing

/// Names of objects, the history in the status bar, imported files, and where new objects go.
@MainActor
struct ActionTests {
    private let model: DocumentModel
    private static let pixel = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg=="

    init() throws {
        let preferences = CanvasPreferences(defaults: nil)
        (preferences.usesGrid, preferences.snapsToShapes) = (false, false)
        model = try DocumentModel(session: DrawingSession(Array(DrawingText.file("one"))), preferences: preferences)
    }

    private func drag(_ from: CGPoint, _ to: CGPoint) {
        model.press(at: from, unit: 1, reach: 6)
        model.move(to: to)
        model.release(at: to)
    }

    private var last: String { model.lastCommand }
    private var info: SelectionInfo { SelectionInfo(model) }

    // MARK: Names and history

    @Test func theHistorySaysWhatWasDoneToWhat() {
        model.select(["a"])
        #expect(info.title == "Rectangle")
        model.rename("a", to: " Router 1 ")
        #expect(model.shape("a")?.name == "Router 1" && last == "Rename a to “Router 1”" && info.title == "Router 1 (Rectangle): Rename")
        drag(CGPoint(x: 300, y: 180), CGPoint(x: 340, y: 220))
        #expect(last == "Resize Router 1" && info.title == "Router 1 (Rectangle): Resize")
        drag(CGPoint(x: 101, y: 140), CGPoint(x: 111, y: 140))
        #expect(last == "Move Router 1")
        model.setText("hello", height: 0, of: "a")
        #expect(last == "Edit Text: Router 1" && info.action == "Edit Text")
        model.perform(model.page.changing(["a"]) { $0.stroke.width = 5 }, name: "stroke width")
        #expect(last == "Change stroke width: Router 1")
        model.select(["a", "b"])
        model.perform(.align(.left))
        #expect(last == "Align Left: Router 1, b" && info.action == nil && info.title == "2 objects: 1 × Rectangle, 1 × Text")
        model.select(["b"])
        #expect(info.title == "Text: Align Left" || info.title == "Text", "\(info.title)")
        model.undo()
        model.undo()
        model.select(["a"])
        #expect(last == "Undo Router 1" && info.action == "Undo")
        model.rename("a", to: "")
        #expect(model.shape("a")?.name == nil && last == "Remove Name: Router 1")
        let count = model.history.entries.count
        model.rename("a", to: "  ")
        #expect(model.history.entries.count == count)
    }

    @Test func menuActionsNameTheirObject() throws {
        model.select(["a"])
        model.perform(.object(.duplicate))
        #expect(last == "Duplicate a" && info.action == "Duplicate" && !model.selection.contains("a"))
        let copy = try #require(model.selection.first)
        model.perform(.object(.delete))
        #expect(last == "Delete \(copy)" && copy != "a")
        model.undo()
        #expect(last == "Undo \(copy)", "it is back")
        model.redo()
        #expect(last == "Redo \(copy)", "it is gone, but still has its name")
        model.select(["a"])
        let count = model.history.entries.count
        for _ in 0 ..< 5 { model.nudge(x: 1, y: 0) }
        #expect(last == "Nudge a" && model.history.entries.count == count + 1, "one line for all of them")
        model.perform(.export)
        #expect(model.history.entries.count == count + 1, "nothing was exported yet")
    }

    @Test func drawnShapesAreNamedByTheirID() {
        model.tool = .shape(.rectangle)
        drag(CGPoint(x: 500, y: 400), CGPoint(x: 600, y: 440))
        #expect(model.selection == ["rectangle-1"] && last == "Draw Rectangle: rectangle-1")
        #expect(info.measures == [.init(name: "Perimeter", value: "280 px"), .init(name: "Area", value: "\(4000.formatted()) px²")], "\(info.measures)")
        model.tool = .shape(.rectangle)
        drag(CGPoint(x: 700, y: 400), CGPoint(x: 800, y: 440))
        model.perform(.object(.delete))
        #expect(last == "Delete rectangle-2" && info.measures.isEmpty)
        model.tool = .arrow
        drag(CGPoint(x: 700, y: 600), CGPoint(x: 800, y: 600))
        #expect(last == "Draw Arrow: connector-1" && info.measures.map(\.name) == ["Length"], "\(last)")
        model.select(["b"])
        #expect(info.measures.isEmpty, "a text has no outline")
        model.paste(Clipboard.text(for: model.page.objects.filter { $0.id != "b" }))
        model.select(Set(model.page.objects.map(\.id)))
        model.nudge(x: 1, y: 0)
        #expect(model.selection.count == 7 && last == "Nudge a, b, rectangle-1 and 4 more", "\(last)")
    }

    @Test func savesAreInTheHistory() {
        model.noteSave(isExplicit: false)
        #expect(model.history.entries.isEmpty, "autosave says nothing")
        model.noteSave(isExplicit: true)
        #expect(last.hasPrefix("Save “Drawing” ("))
        model.noteSave(isExplicit: false, error: CocoaError(.userCancelled))
        #expect(last.hasPrefix("Save"))
        model.noteSave(isExplicit: false, error: CocoaError(.fileWriteOutOfSpace))
        #expect(last.hasPrefix("Not saved: "))
    }

    // MARK: Layers

    @Test func layersAreDraggedInTheList() {
        for _ in 0 ..< 3 { model.addLayer() }
        // The list shows the foremost layer first: 4, 3, 2, 1.
        func list() -> [String] { model.page.allLayers.reversed().map { String($0.name.suffix(1)) } }
        let ids = model.page.allLayers.map(\.id)
        #expect(list() == ["4", "3", "2", "1"])
        model.pickLayer(ids[3])
        model.moveLayer(ids[0], above: 0)
        #expect(list() == ["1", "4", "3", "2"] && last == "Reorder Layer")
        model.pickLayer(ids[1])
        model.pickLayer(ids[3], adds: true)
        model.moveLayer(ids[1], above: 1)
        #expect(list() == ["1", "4", "2", "3"] && last == "Reorder Layers", "both that are picked")
        model.undo()
        #expect(list() == ["1", "4", "3", "2"])
    }

    // MARK: Importing

    @Test func anSVGBecomesShapes() async throws {
        let folder = try TemporaryFolder()
        let svg = folder.url.appending(path: "net.svg"), png = folder.url.appending(path: "photo.png"), bad = folder.url.appending(path: "bad.png")
        try Data("""
        <svg xmlns="http://www.w3.org/2000/svg" width="100" height="60"><linearGradient id="g"><stop stop-color="red"/></linearGradient>
        <rect width="100" height="60" fill="url(#g)"/><circle cx="50" cy="30" r="10"/><text x="5" y="20">Hello</text></svg>
        """.utf8).write(to: svg)
        try #require(Data(base64Encoded: Self.pixel)).write(to: png)
        try Data("no picture".utf8).write(to: bad)
        model.visibleRect = { CGRect(x: 1000, y: 1000, width: 400, height: 200) }
        await model.importPictures([svg])
        let objects = model.page.objects.filter { model.selection.contains($0.id) }
        #expect(objects.map(\.kindName) == ["Rectangle", "Ellipse", "Text"] && objects[0].group != nil && Set(objects.map(\.group)).count == 1)
        #expect(model.shape(objects[0].id)?.rect == CGRect(x: 1150, y: 1070, width: 100, height: 60), "in the middle of the screen")
        #expect(last == "Import “net.svg”: gradients became plain colours")
        await model.importPictures([png, bad], at: CGPoint(x: 10, y: 20))
        let photo = try #require(model.selection.first.flatMap(model.shape))
        #expect(model.selection.count == 1 && photo.name == "photo" && photo.kind == .image && abs(photo.x - 10) <= 1 && info.action == "Import")
        #expect(last.contains("bad.png") && model.history.entries.contains { $0.text == "Import “photo.png”" })
        // What came in can be saved and read again.
        #expect(DrawingReader.read(DrawingWriter.write(model.session.drawing)).drawing == model.session.drawing)
        let count = model.page.objects.count
        model.addLayer()
        model.toggleLayer(model.activeLayer, \.isLocked)
        await model.importPictures([png])
        #expect(model.page.objects.count == count && last.contains("locked"))
    }

    // MARK: Where new objects go

    @Test func newObjectsGoToTheMiddleOfTheScreen() async throws {
        let folder = try TemporaryFolder(), library = ImageLibrary(defaults: nil)
        try #require(Data(base64Encoded: Self.pixel)).write(to: folder.url.appending(path: "dot.png"))
        try library.choose(folder.url)
        // What was on screen when the drawing was opened must not matter.
        model.visibleCenter = CGPoint(x: 5, y: 5)
        model.visibleRect = { CGRect(x: 2000, y: 3000, width: 200, height: 100) }
        #expect(try await model.insert(#require(library.items.first), from: library) == nil)
        #expect(model.selection.first.flatMap(model.shape).map { abs($0.x - 2100) <= 1 && abs($0.y - 3050) <= 1 } == true)
        // Copied objects whose old place is not on screen.
        let text = Clipboard.text(for: model.page.objects.filter { $0.id == "a" })
        model.paste(text)
        #expect(model.selection.first.flatMap(model.shape)?.rect == CGRect(x: 2000, y: 3010, width: 200, height: 80))
        model.visibleRect = { CGRect(x: 0, y: 0, width: 800, height: 600) }
        model.paste(text)
        #expect(model.selection.first.flatMap(model.shape)?.rect.origin == CGPoint(x: 120, y: 120), "beside the original")
    }

    // MARK: DevData

    @Test func aLinkedFileOpensInDevData() throws {
        let host = Host(url: URL(fileURLWithPath: "/Users/me/My Plan/drawing.devdraw"))
        model.host = host
        let url = try #require(model.data.devDataURL(for: DataLink(alias: "x", path: "data/a+b & c.jsonc")))
        #expect(url.absoluteString == "devdata://open?file=/Users/me/My%20Plan/data/a%2Bb%20%26%20c.jsonc")
        #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value == "/Users/me/My Plan/data/a+b & c.jsonc")
    }

    private final class Host: DocumentHost {
        let drawingURL: URL?
        let drawingName = "drawing"
        init(url: URL) { drawingURL = url }
        func sessionDidChange() {}
        func saveNow() {}
        func layersPlaceDidChange() {}
        func printPDF(_: Data, _: PrintScale) {}
    }
}
