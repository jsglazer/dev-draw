// swiftlint:disable line_length
@testable import DevDrawCore
import Foundation
import Testing

struct ImageTests {
    /// A PNG of one pixel.
    static let pixel = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg=="

    @Test func anImageSurvivesTheFile() throws {
        let line = #"{"id": "i", "type": "image", "x": 10, "y": 20, "width": 64, "height": 32, "image": "data:image/png;base64,\#(Self.pixel)"}"#
        let drawing = try Make.drawing(line)
        let shape = try #require(drawing.shape("i"))
        #expect(shape.image?.format == .png)
        #expect(shape.fill == nil && shape.stroke.color == nil)
        let written = String(decoding: DrawingWriter.write(drawing), as: UTF8.self)
        #expect(written.contains("        " + line + "\n"))
        #expect(DrawingReader.read(Array(written.utf8)).drawing == drawing)
    }

    @Test func badImagesAreRefused() {
        for value in ["", "\"data:image/png;base64,\"", "\"data:image/png;base64,%%%\"", "\"data:image/svg+xml;base64,PHN2Zz4=\"",
                      "\"data:image/jpeg;base64,\(Self.pixel)\"", "\"https://example.com/a.png\""]
        {
            let image = value.isEmpty ? "" : ", \"image\": \(value)"
            let result = DrawingReader.read(Make.file(#"{"id": "i", "type": "image", "x": 0, "y": 0, "width": 1, "height": 1\#(image)}"#))
            #expect(result.drawing == nil, "\(value)")
            #expect(result.issues.first?.message.contains("\"image\" is required") == true, "\(value)")
        }
    }

    @Test func draw_ioLeavesOutBase64() throws {
        let image = try #require(ShapeImage(dataURI: "data:image/png,\(Self.pixel)"))
        #expect(image.dataURI == "data:image/png;base64,\(Self.pixel)")
        #expect(ShapeImage(dataURI: "data:image/png;base64,\(Self.pixel)") == image)
    }

    @Test func aCopyKeepsItsPicture() throws {
        let drawing = try Make
            .drawing(#"{"id": "i", "type": "image", "x": 0, "y": 0, "width": 1, "height": 1, "image": "data:image/png;base64,\#(Self.pixel)"}"#)
        let page = drawing.pages[0]
        let copies = page.copies(of: ["i"])
        guard case let .shape(copy) = copies.first else { Issue.record("no copy"); return }
        #expect(copy.image == drawing.shape("i")?.image)
        let objects = try #require(Clipboard.objects(in: Clipboard.text(for: copies)))
        #expect(objects == copies)
    }

    // MARK: draw.io

    /// As draw.io puts it on the clipboard: two pictures, one with a label underneath, a text box and a rectangle, all percent-encoded.
    static var drawio: String {
        let xml = #"""
        <mxGraphModel><root><mxCell id="0"/><mxCell id="1" parent="0"/>\#
        <mxCell id="2" parent="1" style="shape=image;verticalLabelPosition=bottom;labelBackgroundColor=default;verticalAlign=top;aspect=fixed;imageAspect=0;image=data:image/png,\#(pixel);" value="" vertex="1"><mxGeometry height="256" width="256" x="-169" y="599" as="geometry"/></mxCell>\#
        <mxCell id="3" parent="1" style="shape=image;html=1;verticalLabelPosition=bottom;verticalAlign=top;image=data:image/png;base64,\#(pixel);" value="Dev&lt;br&gt;Notes &amp;amp; more" vertex="1"><mxGeometry height="221" width="257" x="156.99761904761925" y="569.0028571428574" as="geometry"/></mxCell>\#
        <mxCell id="5" parent="1" style="text;html=1;whiteSpace=wrap;strokeColor=none;fillColor=none;align=center;verticalAlign=middle;rounded=0;" value="&lt;font style=&quot;font-size: 36px;&quot;&gt;DevNotes&lt;/font&gt;" vertex="1"><mxGeometry height="47" width="189" x="285" y="961" as="geometry"/></mxCell>\#
        <mxCell id="6" parent="1" style="rounded=0;whiteSpace=wrap;html=1;" value="" vertex="1"><mxGeometry height="60" width="120" x="0" y="0" as="geometry"/></mxCell>\#
        </root></mxGraphModel>
        """#
        return xml.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
    }

    @Test func picturesAndTextComeFromDraw_io() throws {
        let result = try #require(DrawioClipboard.read(Self.drawio))
        #expect(result.skipped == 1)
        let shapes = result.objects.compactMap { if case let .shape(shape) = $0 { shape } else { nil } }
        #expect(shapes.map(\.kind) == [.image, .image, .text, .text])
        #expect(shapes[0].x == -169 && shapes[0].y == 599 && shapes[0].width == 256 && shapes[0].group == nil)
        #expect(shapes[1].image == shapes[0].image)
        // The label sits under its picture and moves with it.
        #expect(shapes[2].label.text == "Dev\nNotes & more")
        #expect(shapes[2].y == shapes[1].y + shapes[1].height && shapes[2].group != nil && shapes[2].group == shapes[1].group)
        #expect(shapes[3].label.text == "DevNotes" && shapes[3].label.style.size == 36 && shapes[3].label.style.alignment == .center)
        #expect(shapes[3].verticalAlignment == .middle)
        // The objects can be added to a page as they are.
        let page = Page(id: "p", objects: [])
        let (commands, ids) = Drawing(pages: [page]).adding(result.objects, to: page, x: 0, y: 0)
        #expect(ids.count == 4 && !commands.isEmpty)
    }

    @Test func otherTextIsNotDraw_io() {
        #expect(DrawioClipboard.read("Hello") == nil)
        #expect(DrawioClipboard.read("<mxGraphModel") == nil)
        #expect(DrawioClipboard.read("%3Cdiv%3E") == nil)
    }
}

// swiftlint:enable line_length
