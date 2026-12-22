import CoreGraphics
@testable import DevDrawCore
import Foundation
import Testing

/// SVG files as objects that can be edited.
struct SVGDrawingTests {
    private func read(_ inside: String, size: String = "width=\"200\" height=\"100\" viewBox=\"0 0 200 100\"") throws -> SVGDrawing {
        try #require(SVGDrawing(Data("<svg xmlns=\"http://www.w3.org/2000/svg\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" \(size)>\(inside)</svg>".utf8)))
    }

    private func shapes(_ drawing: SVGDrawing) -> [DrawingShape] { drawing.objects.compactMap { if case let .shape(shape) = $0 { shape } else { nil } } }

    @Test func basicShapesStayWhatTheyAre() throws {
        let drawing = try read("""
        <rect x="10" y="20" width="30" height="40" rx="5" fill="#abc" stroke="red" stroke-width="2"/>
        <circle cx="50" cy="50" r="10" fill="none" stroke="blue" stroke-dasharray="5 3"/>
        <line x1="0" y1="0" x2="10" y2="20" stroke="black" marker-end="url(#m)"/><marker id="m"/>
        <polygon points="0,0 10,0 10,10"/>
        <rect width="5" height="5" fill="none"/>
        """)
        #expect(drawing.objects.count == 4 && drawing.notes.isEmpty && Set(drawing.objects.map(\.group)) == ["group"])
        let shapes = shapes(drawing)
        #expect(shapes.map(\.kind) == [.rectangle, .ellipse, .path])
        #expect(shapes[0].frame == RotatedRect(x: 10, y: 20, width: 30, height: 40, degrees: 0) && shapes[0].radius == 5)
        #expect(shapes[0].fill == RGBA(hex: "#AABBCC") && shapes[0].stroke == Stroke(color: RGBA(hex: "#FF0000"), width: 2))
        #expect(shapes[1].x == 40 && shapes[1].width == 20 && shapes[1].fill == nil && shapes[1].stroke.dash == .dashed)
        #expect(shapes[2].isClosed && shapes[2].points.count == 3 && shapes[2].fill == .black && shapes[2].stroke.color == nil)
        guard case let .connector(line) = drawing.objects[2] else { Issue.record("no line"); return }
        #expect(line.to.place == .free(DrawingPoint(x: 10, y: 20)) && line.endArrow == .arrow && line.startArrow == .none)
    }

    @Test func transformationsAndSizesCount() throws {
        let drawing = try read("""
        <g transform="translate(10 10)"><rect transform="rotate(90)" width="10" height="4" stroke="red"/></g>
        <rect transform="skewX(20)" width="10" height="10"/><rect transform="matrix(1 0 0.5 1 0 0)" width="10" height="10"/>
        """, size: "width=\"400\" viewBox=\"-10 0 200 100\"")
        let shapes = shapes(drawing)
        #expect(shapes[0].rotation == 90 && shapes[0].width == 20 && shapes[0].height == 8 && shapes[0].stroke.width == 2)
        let center = shapes[0].center
        #expect(abs(center.x - 36) < 1e-9 && abs(center.y - 30) < 1e-9)
        #expect(shapes[2].kind == .path && shapes[2].width == 30, "a slanted rectangle is a path")
    }

    @Test func pathsAreRead() {
        #expect(SVGPathData.path("M10 10h10v10H10z").boundingBoxOfPath == CGRect(x: 10, y: 10, width: 10, height: 10))
        #expect(SVGPathData.path("m1,1 2-1.5.5.5").currentPoint == CGPoint(x: 3.5, y: 0))
        #expect(SVGPathData.path("M0 0L10 0 bad 20 20").currentPoint == CGPoint(x: 10, y: 0))
        #expect(SVGPathData.path("L5 5").isEmpty && SVGPathData.path("").isEmpty)
        // Two half circles, with the flags written together.
        let circle = SVGPathData.path("M0 5a5 5 0 0110 0A5 5 0 010 5z").boundingBoxOfPath
        #expect(abs(circle.minY) < 0.01 && abs(circle.maxY - 10) < 0.01 && abs(circle.width - 10) < 0.01, "\(circle)")
        let smooth = SVGPathData.path("M0 0C0 10 10 10 10 0S20-10 20 0Q25 10 30 0T40 0")
        #expect(smooth.currentPoint == CGPoint(x: 40, y: 0) && abs(smooth.boundingBoxOfPath.minY + 7.5) < 0.01, "\(smooth.boundingBoxOfPath)")
    }

    @Test func holesStayOpen() throws {
        let ring = "M0 0H40V40H0zM10 10V30H30V10z"
        let plain = try shapes(read("<path d=\"\(ring)\"/>"))
        #expect(plain.count == 1)
        func isFilled(_ shape: DrawingShape, _ x: Double, _ y: Double) -> Bool { shape.outline.contains(CGPoint(x: x, y: y), using: .winding) }
        #expect(isFilled(plain[0], 5, 20) && !isFilled(plain[0], 20, 20) && isFilled(plain[0], 35, 5) && plain[0].measurement?.area == 1200)
        // Same direction: only the even-odd rule leaves the hole.
        let same = "M0 0H40V40H0zM10 10H30V30H10z"
        #expect(try isFilled(shapes(read("<path d=\"\(same)\"/>"))[0], 20, 20))
        #expect(try !isFilled(shapes(read("<path fill-rule=\"evenodd\" d=\"\(same)\"/>"))[0], 20, 20))
        // The line around the parts does not show the cut to the hole.
        let lined = try shapes(read("<path stroke=\"red\" d=\"\(ring)\"/>"))
        #expect(lined.map { $0.fill != nil } == [true, false, false] && lined.map { $0.stroke.color != nil } == [false, true, true])
        // Parts beside each other are shapes of their own.
        #expect(try shapes(read("<path stroke=\"red\" d=\"M0 0H5V5H0zM10 0H15V5H10z\"/>")).map { $0.fill != nil && $0.stroke.color != nil } == [true, true])
    }

    @Test func looksComeFromEverywhere() throws {
        let drawing = try read("""
        <style>/* a */ .a, rect.b { fill: rgb(255, 0, 0) } #c { fill: hsl(120, 100%, 50%) } g > rect { fill: blue }</style>
        <linearGradient id="g"><stop stop-color="#000"/><stop offset="1" stop-color="#fff"/></linearGradient>
        <linearGradient id="h" xlink:href="#g"/>
        <g fill="yellow" opacity="0.5">
          <rect class="a" width="9" height="9"/><rect class="x b" width="9" height="9"/><rect id="c" class="a" width="9" height="9"/>
          <rect class="a" style="fill: navy" width="9" height="9"/><rect width="9" height="9" fill-opacity="50%"/>
          <rect width="9" height="9" fill="url(#h)"/><rect width="9" height="9" color="lime" fill="currentColor"/>
        </g>
        <rect display="none" width="9" height="9"/><rect visibility="hidden" width="9" height="9"/>
        """)
        let fills = shapes(drawing).map { $0.fill?.hex ?? "none" }
        #expect(fills == ["#FF000080", "#FF000080", "#00FF0080", "#00008080", "#FFFF0040", "#80808080", "#00FF0080"], "\(fills)")
        #expect(drawing.notes == ["gradients became plain colours"])
    }

    @Test func partsCanBeUsedAgain() throws {
        let drawing = try read("""
        <defs><rect id="r" width="10" height="10"/><symbol id="s" viewBox="0 0 10 10"><title>x</title>
        <circle cx="5" cy="5" r="5"><title> The\n dot </title></circle></symbol></defs>
        <use href="#r" x="20" y="5"/><use xlink:href="#s" x="50" width="20" height="20"/>
        <svg x="100" y="50" viewBox="0 0 1 1" width="10" height="10"><rect width="1" height="1"/></svg>
        """)
        let shapes = shapes(drawing)
        #expect(shapes.map(\.x) == [20, 50, 100] && shapes.map(\.y) == [5, 0, 50] && shapes.map(\.width) == [10, 20, 10])
        #expect(shapes[1].name == "The dot" && shapes[0].name == nil)
    }

    @Test func textsCanBeEdited() throws {
        let svg = """
        <text x="100" y="50" font-size="20" text-anchor="middle" font-family="Georgia, serif" font-weight="bold" fill="red">a*b <tspan>c</tspan>
          <tspan x="100" dy="24" font-style="italic">Next</tspan></text>
        <text transform="rotate(-90)" font-size="10" x="-50" y="20">up</text>
        """
        let data = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"200\" height=\"100\">\(svg)</svg>".utf8)
        let drawing = try #require(SVGDrawing(data) { SVGDrawing.TextSize(width: 40, height: 2 * $0.style.size, baseline: $0.style.size) })
        let shapes = shapes(drawing)
        #expect(shapes.map(\.label.text) == [#"**a\*b c**"#, "***Next***", "up"] && shapes.allSatisfy { $0.kind == .text })
        #expect(try shapes[0].label.style == LabelStyle(
            font: #require(LabelFont(rawValue: "Georgia")),
            size: 20,
            alignment: .center,
            color: RGBA(red: 1, green: 0, blue: 0),
        ))
        #expect(shapes[0].x == 78 && shapes[0].y == 30 && shapes[0].width == 44 && shapes[1].y == 54)
        // Upright text starts at 20, 50 and runs up.
        #expect(shapes[2].rotation == -90 && abs(shapes[2].center.y - (50 - 22)) < 1e-9 && abs(shapes[2].center.x - 20) < 1e-9)
    }

    @Test func whatCannotBeUsedIsRefusedOrNoted() throws {
        #expect(SVGDrawing(Data("no svg".utf8)) == nil && SVGDrawing(Data("<svg width=\"9\" height=\"9\"/>".utf8)) == nil)
        let many = String(repeating: "<rect width=\"1\" height=\"1\"/>", count: SVGDrawing.maxObjects + 1)
        #expect(SVGDrawing(Data("<svg width=\"9\" height=\"9\">\(many)</svg>".utf8)) == nil)
        let drawing = try read("<rect width=\"9\" height=\"9\" filter=\"url(#f)\"/><image width=\"9\" height=\"9\" href=\"http://x.org/a.png\"/>")
        #expect(drawing.objects.count == 1 && drawing.notes.count == 2 && drawing.objects[0].group == nil)
        // Ten levels of ten uses each would be ten billion shapes, and the last one uses itself.
        let levels = (0 ..< 10).map { level in "<g id=\"l\(level)\">" + String(repeating: "<use href=\"#l\(level + 1)\"/>", count: 10) + "</g>" }.joined()
        #expect(SVGDrawing(Data("<svg width=\"9\" height=\"9\">\(levels)<g id=\"l10\"><use href=\"#l10\"/></g></svg>".utf8)) == nil)
    }

    @Test func aLongPathStaysWithinTheLimit() throws {
        let points = (0 ..< 20000).map { "\(Double($0) / 100),\($0 % 2 == 0 ? 10 : 90)" }.joined(separator: " ")
        let shapes = try shapes(read("<polyline fill=\"none\" stroke=\"red\" points=\"\(points)\"/>"))
        #expect(shapes.count == 1 && shapes[0].points.count <= DrawingLimits.maxPoints)
    }
}
