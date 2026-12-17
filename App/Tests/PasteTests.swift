@testable import DevDraw
import DevDrawCore
import Foundation
import Testing

/// Pictures and draw.io objects from the clipboard.
@MainActor
struct PasteTests {
    private let model: DocumentModel
    private static let pixel = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg=="

    init() throws { model = try .sample() }

    private static func cell(_ id: Int, x: Int) -> String {
        "<mxCell id=\"\(id)\" parent=\"1\" style=\"shape=image;image=data:image/png,\(pixel);\" value=\"\" vertex=\"1\">"
            + "<mxGeometry width=\"100\" height=\"100\" x=\"\(x)\" y=\"900\" as=\"geometry\"/></mxCell>"
    }

    @Test func picturesFromDraw_ioAreCentredOnTheScreen() throws {
        model.visibleCenter = CGPoint(x: 400, y: 300)
        let xml = "<mxGraphModel><root><mxCell id=\"0\"/><mxCell id=\"1\" parent=\"0\"/>\(Self.cell(2, x: -500))\(Self.cell(3, x: -300))</root></mxGraphModel>"
        try model.paste(#require(xml.addingPercentEncoding(withAllowedCharacters: .alphanumerics)))
        #expect(model.selection == ["image-1", "image-2"])
        // They keep their distance.
        #expect(model.shape("image-1")?.x == 250 && model.shape("image-2")?.x == 450 && model.shape("image-1")?.y == 250)
        #expect(model.shape("image-1")?.image?.format == .png)
    }

    @Test func aCopiedPictureBecomesAnImage() throws {
        #expect(try model.paste(picture: #require(Data(base64Encoded: Self.pixel))))
        #expect(model.selection == ["image-1"] && model.shape("image-1")?.width == 1)
        #expect(!model.paste(picture: Data("not a picture".utf8)))
        let saved = DrawingWriter.write(model.session.drawing)
        #expect(DrawingReader.read(saved).drawing == model.session.drawing)
        model.undo()
        #expect(model.shape("image-1") == nil)
    }
}
