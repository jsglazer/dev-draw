import CoreGraphics
@testable import DevDraw
import DevDrawCore
import DevDrawRender
import Foundation
import ImageIO
import Testing

/// The image library in a real folder, and its pictures in a drawing.
@MainActor
struct LibraryTests {
    private static let svg = """
    <svg xmlns="http://www.w3.org/2000/svg" width="120" height="60" viewBox="0 0 120 60">
      <rect width="60" height="60" fill="#ff0000"/>
      <text x="60" y="50" font-size="12" text-anchor="middle">{{name}}</text>
    </svg>
    """
    private static let pixel = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg==") ?? Data()

    private let folder: TemporaryFolder
    private let library = ImageLibrary(defaults: nil)
    private let model: DocumentModel

    init() throws {
        folder = try TemporaryFolder()
        try Data(Self.svg.utf8).write(to: folder.url.appending(path: "cpu.svg"))
        try Self.pixel.write(to: folder.url.appending(path: "dot.png"))
        try Data("no picture".utf8).write(to: folder.url.appending(path: "note.txt"))
        try library.choose(folder.url)
        model = try .sample()
    }

    private func item(_ name: String) throws -> ImageLibrary.Item { try #require(library.items.first { $0.id == name }) }

    /// Red, green, blue and alpha from 0 to 255 at a place in a picture.
    private func color(of image: ShapeImage, x: Double, y: Double) throws -> [UInt8] {
        let source = try #require(CGImageSourceCreateWithData(image.bytes as CFData, nil)), picture = try #require(CGImageSourceCreateImageAtIndex(
            source,
            0,
            nil,
        ))
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try #require(CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue,
        ))
        let width = Double(picture.width), height = Double(picture.height)
        context.draw(picture, in: CGRect(x: -(x * width).rounded(), y: -((1 - y) * height).rounded(), width: width, height: height))
        return pixel
    }

    @Test func theFolderIsListed() throws {
        #expect(library.items.map(\.id) == ["cpu.svg", "dot.png"] && library.problem == nil)
        try Self.pixel.write(to: folder.url.appending(path: "New.PNG"))
        library.load()
        #expect(library.items.count == 3)
        library.forget()
        #expect(!library.isReady && library.items.isEmpty && folder.names.contains("cpu.svg"), "the files stay")
    }

    @Test func anSVGIsDrawnWithoutItsPlaceholders() async throws {
        let picture = try await library.picture(item("cpu.svg"))
        #expect(picture.width == 120 && picture.height == 60 && picture.fieldNames == ["name"] && picture.image.format == .png)
        let left = try color(of: picture.image, x: 0.1, y: 0.2), right = try color(of: picture.image, x: 0.9, y: 0.2)
        #expect(left[0] > 240 && left[1] < 20 && left[2] < 20 && left[3] == 255, "\(left)")
        #expect(right[3] == 0, "the rest is transparent: \(right)")
        // Nothing of the text is left where it was, neither on the red nor beside it.
        for x in stride(from: 0.51, to: 0.75, by: 0.01) { #expect(try color(of: picture.image, x: x, y: 0.78)[3] == 0) }
        #expect(picture.preview(picture.fields, side: 128) != nil)
    }

    @Test func fieldsAreSavedBesideThePicture() async throws {
        let field = ImageField(text: "{{ip}}", place: DrawingPoint(x: 0.5, y: 0.5))
        try library.setFields([field], of: item("cpu.svg"))
        #expect(folder.names.contains("cpu.svg.fields.json") && library.items.count == 2)
        let picture = try await library.picture(item("cpu.svg"))
        #expect(picture.addedFields == [field] && picture.fieldNames == ["name", "ip"])
        #expect(try Data(contentsOf: folder.url.appending(path: "cpu.svg")) == Data(Self.svg.utf8), "the picture itself is not changed")
    }

    @Test func aPictureGoesWhereItIsDropped() async throws {
        let text = try DocumentModel.dragText(for: [item("cpu.svg"), item("dot.png")])
        #expect(DocumentModel.draggedItems(text, in: library).map(\.id) == ["cpu.svg", "dot.png"])
        #expect(DocumentModel.draggedItems("cpu.svg", in: library).isEmpty)
        #expect(try await model.insert(item("cpu.svg"), from: library, at: CGPoint(x: 300, y: 200)) == nil)
        let shape = try #require(model.selectedPicture)
        #expect(shape.rect == CGRect(x: 240, y: 170, width: 120, height: 60) && shape.fieldNames == ["name"])
        #expect(model.lastCommand == "Insert cpu: image-1")
        #expect(DrawingReader.read(DrawingWriter.write(model.session.drawing)).drawing == model.session.drawing)
        model.undo()
        #expect(model.selectedPicture == nil)
    }

    @Test func aBrokenPictureSaysSo() async throws {
        try Data("<svg".utf8).write(to: folder.url.appending(path: "bad.svg"))
        library.load()
        let before = model.session.drawing
        #expect(try await model.insert(item("bad.svg"), from: library)?.contains("bad.svg") == true)
        #expect(model.session.drawing == before)
    }

    @Test func picturesAreAddedWithoutReplacingAny() async throws {
        let other = try TemporaryFolder(), new = other.url.appending(path: "dot.png")
        try Self.pixel.write(to: new)
        try await library.add([new])
        #expect(library.items.map(\.id) == ["cpu.svg", "dot 2.png", "dot.png"])
        await #expect(throws: ImageLibrary.Problem.self) { try await library.add([folder.url.appending(path: "note.txt")]) }
        #expect(library.items.count == 3)
    }

    @Test func severalPicturesAreInsertedAndSelected() async throws {
        let count = model.page.objects.count
        #expect(try await model.insert([item("cpu.svg"), item("dot.png")], from: library, at: CGPoint(x: 300, y: 200)) == nil)
        #expect(model.page.objects.count == count + 2 && model.selection.count == 2)
        let middles = model.shapes.filter { model.selection.contains($0.id) }.map { CGPoint(x: $0.rect.midX, y: $0.rect.midY) }
        #expect(middles.first == CGPoint(x: 300, y: 200) && middles.last != middles.first)
    }

    @Test func picturesAreDeletedWithTheirFields() async throws {
        try library.setFields([ImageField(text: "{{ip}}", place: DrawingPoint(x: 0.5, y: 0.5))], of: item("cpu.svg"))
        try Self.pixel.write(to: folder.url.appending(path: "other.png"))
        library.load()
        try await library.remove([item("cpu.svg"), item("dot.png")], usesTrash: false)
        #expect(library.items.map(\.id) == ["other.png"])
        #expect(Set(folder.names) == ["note.txt", "other.png"], "nothing else is touched")
        // A file that is already gone is reported, and the list is right afterwards.
        let gone = try item("other.png")
        try FileManager.default.removeItem(at: gone.url)
        await #expect(throws: (any Error).self) { try await library.remove([gone], usesTrash: false) }
        #expect(library.items.isEmpty)
    }

    @Test func clicksSelectOneOrSeveral() {
        let shown = ["a", "b", "c", "d"]
        var picked = LibrarySelection()
        picked.pick("b", of: shown)
        #expect(picked.ids == ["b"])
        picked.pick("d", of: shown, extends: true)
        #expect(picked.ids == ["b", "c", "d"])
        picked.pick("a", of: shown, extends: true)
        #expect(picked.ids == ["a", "b"], "the range still starts at b")
        picked.pick("d", of: shown, adds: true)
        #expect(picked.ids == ["a", "b", "d"])
        picked.pick("a", of: shown, adds: true)
        #expect(picked.ids == ["b", "d"])
        picked.pick("c", of: ["c", "d"], adds: true)
        #expect(picked.ids == ["c", "d"], "one that the filter hides is no longer selected")
        picked.pick("c", of: shown)
        #expect(picked.ids == ["c"])
    }

    @Test func aPictureOfTheDrawingCanBeSaved() async throws {
        try await model.insert(item("cpu.svg"), from: library)
        let shape = try #require(model.selectedPicture)
        model.saveToLibrary(library)
        #expect(model.lastCommand.contains(shape.id))
        #expect(try await library.picture(item("\(shape.id).png")).addedFields == shape.fields)
    }

    @Test func aRowOfAFileFillsThePicture() async throws {
        let csv = folder.url.appending(path: "inv.csv")
        try Data("name,ip\nnas01,10.0.0.5\nsw1,10.0.0.6\n".utf8).write(to: csv)
        let host = LibraryHost()
        host.drawingURL = folder.url.appending(path: "d.devdraw")
        model.host = host
        #expect(await model.data.link(csv, as: "hosts") == nil)
        try await model.insert(item("cpu.svg"), from: library)
        let shape = try #require(model.selectedPicture), source = try await model.data.source(for: "hosts").get()
        #expect(model.link(shape.id, to: (ImageRow(alias: "hosts", table: "", keyColumn: "name", key: "nas01", columns: ["name": "ip"]), source)) == nil)
        let key = try #require(model.selectedPicture?.fieldValues["name"])
        #expect(model.variables.value(of: key) == "10.0.0.5")

        try Data("name,ip\nnas01,10.9.9.9\nsw1,10.0.0.6\n".utf8).write(to: csv)
        await model.data.reload()
        #expect(model.variables.value(of: key) == "10.9.9.9", "Reload Data is enough")
        #expect(model.link(shape.id, to: nil) == nil && model.selectedPicture?.fieldValues.isEmpty == true)
    }
}

@MainActor
private final class LibraryHost: DocumentHost {
    var drawingName = "d"
    var drawingURL: URL?
    func sessionDidChange() {}
    func saveNow() {}
    func layersPlaceDidChange() {}
    func printPDF(_: Data, _: PrintScale) {}
}
