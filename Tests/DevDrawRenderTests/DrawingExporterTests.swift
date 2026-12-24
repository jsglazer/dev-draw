import CoreGraphics
@testable import DevDrawCore
@testable import DevDrawRender
import Foundation
import ImageIO
import Testing

#if canImport(AppKit)
    import AppKit
#endif

@MainActor
struct DrawingExporterTests {
    /// Every kind of object, with turned shapes, transparency, dashes, equations and connector labels.
    private static let objects = ##"""
    {"id": "a", "type": "rectangle", "x": 40, "y": 40, "width": 180, "height": 80, "radius": 8, "fill": "#E3F0FF",
     "text": ["**Bold** [link](https://example.com)", "$\\frac{a}{\\sqrt{b}}$ and `code`"]},
    {"id": "b", "type": "ellipse", "x": 400, "y": 200, "width": 140, "height": 90, "rotation": 20, "fill": "#FF000080", "text": "Turned $x^2$"},
    {"id": "c", "type": "cylinder", "x": 60, "y": 300, "width": 120, "height": 90, "text": "$\\hat\\beta$"},
    {"id": "d", "type": "path", "x": 300, "y": 30, "width": 90, "height": 60, "points": [[0, 0.5], [0.3, 0], [1, 0.4], [0.6, 1]],
     "closed": true, "smooth": true, "fill": "#FFE0F0"},
    {"id": "t", "type": "text", "x": 420, "y": 60, "width": 100, "height": 20, "text": "Plain text"},
    {"id": "k1", "type": "connector", "from": {"shape": "a"}, "to": {"shape": "b"}, "route": "elbow", "text": "label"},
    {"id": "k2", "type": "connector", "from": {"shape": "a"}, "to": {"shape": "c"}, "route": "curved", "startArrow": "arrow", "dash": "dashed"},
    {"id": "k3", "type": "connector", "from": {"shape": "c"}, "to": {"shape": "b"}, "dash": "dotted", "strokeWidth": 3}
    """##

    private func page(_ objects: String = objects) throws -> Page {
        let text = "{\"format\": \"devdraw\", \"version\": 1, \"pages\": [{\"id\": \"p\", \"objects\": [\(objects)]}]}"
        return try #require(DrawingReader.read(Array(text.utf8)).drawing).pages[0]
    }

    private func svg(_ page: Page, _ options: ExportOptions = ExportOptions()) throws -> String {
        try String(decoding: DrawingExporter.data(for: page, .none, as: .svg, options), as: UTF8.self)
    }

    private func image(_ data: Data) throws -> CGImage {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    private func pdfPage(_ data: Data) throws -> CGPDFPage {
        let provider = try #require(CGDataProvider(data: data as CFData))
        return try #require(CGPDFDocument(provider)?.page(at: 1))
    }

    /// A picture that is red at the top and blue at the bottom, so that one upside down shows.
    private func redOverBlue() throws -> String {
        let context = try #require(PNGFile.context(width: 4, height: 4))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 2))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 2, width: 4, height: 2))
        let picture = try #require(context.makeImage())
        let data = try #require(PNGFile.data(picture, scale: 1))
        return data.base64EncodedString()
    }

    @Test func picturesAreDrawnTheRightWayUpInEveryFormat() throws {
        let base64 = try redOverBlue()
        let page = try self.page(#"{"id": "i", "type": "image", "x": 0, "y": 0, "width": 100, "height": 100, "image": "data:image/png;base64,\#(base64)"}"#)
        var options = ExportOptions(scale: 1)
        options.margin = 0
        let picture = try image(DrawingExporter.data(for: page, .none, as: .png, options))
        #expect(picture.width == 100 && picture.height == 100)
        let context = try #require(PNGFile.context(width: 100, height: 100))
        context.draw(picture, in: CGRect(x: 0, y: 0, width: 100, height: 100))
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        let row = context.bytesPerRow
        // The context's memory starts with the top row.
        #expect(pixels[10 * row + 200] > 200 && pixels[10 * row + 202] < 50, "top is red")
        #expect(pixels[90 * row + 200] < 50 && pixels[90 * row + 202] > 200, "bottom is blue")
        let tag = #"<image x="0" y="0" width="100" height="100" preserveAspectRatio="none" href="data:image/png;base64,\#(base64)"/>"#
        #expect(try svg(page, options).contains(tag))
        #expect(try pdfPage(DrawingExporter.data(for: page, .none, as: .pdf, options)).getBoxRect(.mediaBox).width == 100)
    }

    @Test func theAreaAndTheLayersDecideWhatIsExported() throws {
        let layers = #""layers": [{"id": "one", "name": "1", "hidden": true}, {"id": "two", "name": "2", "print": false}], "#
        let boxes = [("a", 0, "one"), ("b", 200, "one"), ("c", 400, "two")].map { id, x, layer in
            #"{"id": "\#(id)", "type": "rectangle", "x": \#(x), "y": 0, "width": 100, "height": 100, "stroke": "none", "layer": "\#(layer)"}"#
        }
        let objects = boxes.joined(separator: ", ")
        let text = #"{"format": "devdraw", "version": 1, "pages": [{"id": "p", \#(layers)"objects": [\#(objects)]}]}"#
        let page = try #require(DrawingReader.read(Array(text.utf8)).drawing).pages[0]
        func size(_ area: ExportArea) throws -> [Int] {
            var options = ExportOptions(scale: 1, margin: 0)
            options.area = area
            let picture = try image(DrawingExporter.data(for: page, .none, as: .png, options))
            return [picture.width, picture.height]
        }
        #expect(try size(.extents) == [300, 100], "a hidden layer is printed, and one that is not set to print is left out")
        #expect(try size(.selection(["b"])) == [100, 100])
        #expect(try size(.selection(["b", "c"])) == [300, 100], "what is picked by hand is exported from any layer")
        #expect(try size(.rectangle(CGRect(x: -50, y: -50, width: 500, height: 400))) == [500, 400])
        #expect(throws: ExportError.emptySelection) { try size(.selection([])) }
        #expect(throws: ExportError.noPaper) { try size(.page) }
    }

    @Test func aJPEGHasAWhiteBackground() throws {
        let page = try self.page(##"{"id": "a", "type": "ellipse", "x": 0, "y": 0, "width": 100, "height": 50, "fill": "#FF0000", "stroke": "none"}"##)
        let data = try DrawingExporter.data(for: page, .none, as: .jpeg, ExportOptions(isTransparent: true, scale: 2, margin: 0))
        #expect(ShapeImage.format(of: data) == .jpeg)
        let picture = try image(data)
        #expect(picture.width == 200 && picture.height == 100)
        let context = try #require(PNGFile.context(width: 200, height: 100))
        context.draw(picture, in: CGRect(x: 0, y: 0, width: 200, height: 100))
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        #expect(pixels[0] > 240 && pixels[1] > 240 && pixels[2] > 240, "the corner is white")
        let middle = 50 * context.bytesPerRow + 400
        #expect(pixels[middle] > 240 && pixels[middle + 1] < 20)
        #expect(ExportFormat(fileExtension: "JPG") == .jpeg && ExportFormat(fileExtension: "jpeg") == .jpeg && ExportFormat(fileExtension: "gif") == nil)
    }

    @Test func picturesFromTheClipboardKeepTheirSize() throws {
        let base64 = try redOverBlue()
        let data = try #require(Data(base64Encoded: base64))
        let imported = try #require(PictureImport.picture(from: data))
        #expect(imported.image.format == .png && imported.width == 4 && imported.height == 4)
        #expect(PictureImport.picture(from: Data("text".utf8)) == nil)
        // A TIFF becomes a PNG.
        let tiff = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(tiff, "public.tiff" as CFString, 1, nil))
        let picture = try image(data)
        CGImageDestinationAddImage(destination, picture, nil)
        #expect(CGImageDestinationFinalize(destination))
        #expect(PictureImport.picture(from: tiff as Data)?.image.format == .png)
    }

    @Test func aWholePageHasTheSizeOfItsPaper() throws {
        var options = ExportOptions(scale: 1)
        options.area = .page
        #expect(throws: ExportError.noPaper) { try DrawingExporter.data(for: self.page(), .none, as: .png, options) }
        let text = "{\"format\": \"devdraw\", \"version\": 1, \"pages\": [{\"id\": \"p\", \"paper\": [792, 612], \"objects\": [\(Self.objects)]}]}"
        let page = try #require(DrawingReader.read(Array(text.utf8)).drawing).pages[0]
        let picture = try image(DrawingExporter.data(for: page, .none, as: .png, options))
        #expect(picture.width == 792 && picture.height == 612)
        #expect(try pdfPage(DrawingExporter.data(for: page, .none, as: .pdf, options)).getBoxRect(.mediaBox) == CGRect(x: 0, y: 0, width: 792, height: 612))
        #expect(try svg(page, options).contains("viewBox=\"0 0 792 612\""))
        options.area = .extents
        #expect(try image(DrawingExporter.data(for: page, .none, as: .png, options)).width < 600)
    }

    @Test func svgNeedsNoFontsAndHoldsNoPictures() throws {
        let text = try svg(page())
        for word in ["<text", "font", "<image", "<style", "http://www.w3.org/1999/xlink"] { #expect(!text.contains(word), "\(word)") }
        #expect(XMLParser(data: Data(text.utf8)).parse())
        #expect(text.contains("<g transform=\"rotate(20 470 245)\">") && text.contains("fill=\"#FF0000\" fill-opacity=\"0.502\""))
        #expect(try text == svg(page()), "the same drawing gives the same file")
    }

    @Test func pdfHoldsNoPictures() throws {
        let page = try pdfPage(DrawingExporter.data(for: self.page(), .none, as: .pdf))
        // Transparency groups would be forms; pictures would be images.
        var resources: CGPDFDictionaryRef?, objects: CGPDFDictionaryRef?
        let dictionary = try #require(page.dictionary)
        #expect(CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources))
        if let resources, CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects {
            CGPDFDictionaryApplyBlock(objects, { _, object, _ in
                var stream: CGPDFStreamRef?, name: UnsafePointer<CChar>?
                if CGPDFObjectGetValue(object, .stream, &stream), let stream, let info = CGPDFStreamGetDictionary(stream),
                   CGPDFDictionaryGetName(info, "Subtype", &name), let name, String(cString: name) == "Image" { Issue.record("an image") }
                return true
            }, nil)
        }
    }

    /// All formats show the same part of the page with everything in the same place as on screen.
    @Test func everyFormatMatchesTheCanvas() throws {
        let page = try self.page()
        let area = try #require(DrawingRenderer().bounds(of: page.objects, on: page)).insetBy(dx: -10, dy: -10).integral
        let width = Int(area.width) * 2, height = Int(area.height) * 2
        let canvas = try Bitmap(width: width, height: height, scale: 2) { context in
            context.translateBy(x: -area.minX, y: -area.minY)
            DrawingRenderer().draw(page, in: context)
        }
        let whole = CGRect(origin: .zero, size: area.size)
        func upright(_ context: CGContext) {
            context.translateBy(x: 0, y: area.height)
            context.scaleBy(x: 1, y: -1)
        }
        let picture = try image(DrawingExporter.data(for: page, .none, as: .png))
        #expect(picture.width == width && picture.height == height)
        let png = try Bitmap(width: width, height: height, scale: 2) { upright($0); $0.draw(picture, in: whole) }
        #expect(canvas.contradictions(with: png) == 0)
        let document = try pdfPage(DrawingExporter.data(for: page, .none, as: .pdf))
        #expect(document.getBoxRect(.mediaBox) == whole)
        let pdf = try Bitmap(width: width, height: height, scale: 2) { upright($0); $0.drawPDFPage(document) }
        #expect(canvas.contradictions(with: pdf) == 0)
        #if canImport(AppKit)
            let drawn = try #require(NSImage(data: Data(svg(page).utf8)))
            #expect(drawn.size == area.size)
            let outlines = try Bitmap(width: width, height: height, scale: 2) { context in
                upright(context)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
                drawn.draw(in: whole)
                NSGraphicsContext.restoreGraphicsState()
            }
            #expect(canvas.contradictions(with: outlines) == 0)
        #endif
    }

    @Test func aLineInFrontJumpsOverTheOneBehind() throws {
        let behind = #"{"id": "v", "type": "connector", "from": {"point": [100, 0]}, "to": {"point": [100, 200]}, "endArrow": "none"}"#
        let front = #"{"id": "h", "type": "connector", "from": {"point": [0, 100]}, "to": {"point": [200, 100]}, "endArrow": "none""#
        func paths(_ jumps: String) throws -> [String] {
            try svg(page(behind + ", " + front + jumps + "}")).components(separatedBy: "d=\"").dropFirst().map { $0.prefix { $0 != "\"" } }.map(String.init)
        }
        #expect(try paths("").allSatisfy { !$0.contains("C") })
        #expect(try paths(#", "jumps": "arc""#).last?.contains("C") == true, "the front line hops in curves")
        #expect(try paths(#", "jumps": "gap""#).last?.components(separatedBy: "M").count == 3, "and leaves a gap in two pieces")
        #expect(try paths(#", "jumps": "arc""#).first?.contains("C") == false, "the line behind stays straight")
    }

    @Test func theBackgroundCanBeLeftOut() throws {
        func cornerAlpha(_ options: ExportOptions) throws -> UInt8 {
            let picture = try image(DrawingExporter.data(for: page(), .none, as: .png, options))
            var pixel = [UInt8](repeating: 0, count: 4)
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let context = try #require(CGContext(
                data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue,
            ))
            context.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
            return pixel[3]
        }
        #expect(try cornerAlpha(ExportOptions()) == 255 && cornerAlpha(ExportOptions(isTransparent: true)) == 0)
        let white = "fill=\"#FFFFFF\""
        let count = try svg(page()).components(separatedBy: white).count
        #expect(try svg(page(), ExportOptions(isTransparent: true)).components(separatedBy: white).count == count - 1)
    }

    @Test func theAreaHoldsEverythingThatIsDrawn() throws {
        // A thick outline, text that is taller than its shape, a wide equation and an arrowhead, each at the edge.
        let objects = #"""
        {"id": "a", "type": "rectangle", "x": -200, "y": 0, "width": 100, "height": 20, "strokeWidth": 20, "text": ["one", "two", "three", "four"]},
        {"id": "b", "type": "text", "x": 0, "y": 0, "width": 30, "height": 20, "text": "$a+b+c+d+e+f+g+h$"},
        {"id": "c", "type": "connector", "from": {"point": [0, 100]}, "to": {"point": [0, 200]}, "strokeWidth": 5}
        """#
        let page = try self.page(objects)
        let box = try #require(DrawingRenderer().bounds(of: page.objects, on: page))
        let drawn = try Bitmap(width: 800, height: 500) { context in
            context.translateBy(x: 400, y: 150)
            DrawingRenderer().draw(page.objects, of: page, on: ContextSurface(context: context))
        }
        let ink = try #require(drawn.inkBounds).offsetBy(dx: -400, dy: -150)
        #expect(box.insetBy(dx: -1.5, dy: -1.5).contains(ink), "\(box) \(ink)")
        #expect(box.width - ink.width < 8 && box.height - ink.height < 12, "\(box) \(ink)")
    }

    /// The comparison itself must notice when something sits only a little off.
    @Test func theComparisonNoticesASmallShift() throws {
        let page = try self.page()
        let pictures = try [0.0, 1.5].map { shift in
            try Bitmap(width: 1200, height: 800, scale: 2) { context in
                context.translateBy(x: shift, y: 0)
                DrawingRenderer().draw(page.objects, of: page, on: ContextSurface(context: context))
            }
        }
        #expect(pictures[0].contradictions(with: pictures[1]) > 100)
    }

    @Test func impossibleExportsSayWhy() throws {
        #expect(throws: ExportError.emptyPage) { try DrawingExporter.data(for: page(""), .none, as: .png) }
        let wide = #"{"id": "a", "type": "rectangle", "x": -100000, "y": -100000, "width": 100000, "height": 100000, "stroke": "none"}"#
        #expect(throws: ExportError.tooLarge(megapixels: 40016)) { try DrawingExporter.data(for: page(wide), .none, as: .png) }
        #expect(try !DrawingExporter.data(for: page(wide), .none, as: .svg).isEmpty)
    }

    @Test func numbersInSVGAreShort() {
        for (value, text) in [(1.0, "1"), (-0.0001, "0"), (2.50001, "2.5"), (-100_000.125, "-100000.125")] { #expect(SVGSurface.number(value) == text) }
    }

    /// The line stops at its label instead of being painted over, so a transparent export has no white box.
    @Test func linesAreInterruptedUnderTheirLabels() throws {
        let line = ##"""
        {"id": "c", "type": "connector", "from": {"point": [0, 50]}, "to": {"point": [300, 50]}, "stroke": "#0000FF", "strokeWidth": 4, "text": ". ."}
        """##
        let page = try self.page(line)
        let drawn = try Bitmap(width: 300, height: 100) { DrawingRenderer().draw(page.objects, of: page, on: ContextSurface(context: $0)) }
        #expect(drawn.ink(in: CGRect(x: 60, y: 46, width: 40, height: 8)) > 100)
        #expect(drawn.ink(in: CGRect(x: 149, y: 46, width: 3, height: 4)) == 0)
    }
}
