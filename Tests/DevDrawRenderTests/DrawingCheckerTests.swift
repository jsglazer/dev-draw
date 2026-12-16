import CoreGraphics
import DevDrawCore
@testable import DevDrawRender
import Foundation
import Testing

private func file(_ objects: String) -> [UInt8] {
    Array("{\"format\": \"devdraw\", \"version\": 1, \"pages\": [{\"id\": \"p\", \"objects\": [\(objects)]}]}".utf8)
}

private func box(_ id: String, text: String, width: Int = 200) -> String {
    "{\"id\": \"\(id)\", \"type\": \"rectangle\", \"x\": 100, \"y\": 100, \"width\": \(width), \"height\": 50, \"text\": \(text)}"
}

struct DrawingCheckerTests {
    @Test func aCorrectFileHasNoIssues() {
        let issues = DrawingChecker.check(file(box("a", text: #"["**Let** $\\frac{\\beta}{\\nu}$", "- `code` é, “quoted” → $100"]"#)))
        #expect(issues == [])
    }

    @Test(arguments: ["frac", "beta", "nu", "theta", "rho"])
    func singleBackslashesAreErrors(_ command: String) {
        let issues = DrawingChecker.check(file(box("a", text: "\"$\\\(command){x}{y}$\"")))
        #expect(issues.count == 1 && issues[0].objectID == "a" && issues[0].message.contains("write \\\\\(command)"))
        #expect(!DrawingChecker.passes(issues))
    }

    @Test func badEquationsAreErrorsButTheFileOpens() {
        let bytes = file(box("good", text: "\"$x$\"") + "," + box("bad", text: #""$\\frac{a}{b$ and $\\nosuchcommand$""#))
        let issues = DrawingChecker.check(bytes)
        #expect(issues.map(\.objectID) == ["bad", "bad"])
        #expect(!DrawingChecker.passes(issues))
        #expect(DrawingReader.read(bytes).drawing != nil)
    }

    @Test func wideEquationsAndMissingCharactersAreWarnings() {
        let issues = DrawingChecker.check(file(box("wide", text: "\"$a+b+c+d+e+f$\"", width: 60) + "," + box("han", text: "\"a 漢漢 b\"")))
        #expect(issues.map(\.objectID) == ["wide", "han"])
        #expect(issues.allSatisfy { $0.severity == .warning })
        #expect(issues.last?.message.contains("has no \"漢\".") == true)
        #expect(DrawingChecker.passes(issues))
    }

    @Test func connectorLabelsAreCheckedToo() {
        let connector = #"{"id": "c", "type": "connector", "from": {"shape": "a"}, "to": {"point": [0, 0]}, "text": "$\\bad$"}"#
        #expect(DrawingChecker.check(file(box("a", text: "\"x\"") + "," + connector)).map(\.objectID) == ["c"])
    }

    @Test func hostileLabelsEndQuickly() {
        let macros = String(repeating: "\\\\def\\\\a{\\\\a\\\\a}", count: 20)
        let long = String(repeating: "word $x$ ", count: 2200)
        let objects = [
            box("macros", text: "\"$\(macros)\\\\a$\""),
            box("deep", text: "\"$\(String(repeating: "{", count: 3000))$\""),
            box("long", text: "\"\(long)\""),
        ]
        let time = ContinuousClock().measure { #expect(DrawingChecker.check(file(objects.joined(separator: ","))).count >= 2) }
        #expect(time < .seconds(20))
    }
}

@MainActor
struct DrawingRendererTests {
    private func render(_ objects: String, grid: Grid? = nil) throws -> CGContext {
        let drawing = try #require(DrawingReader.read(file(objects)).drawing)
        let context = try #require(CGContext(
            data: nil,
            width: 400,
            height: 300,
            bitsPerComponent: 8,
            bytesPerRow: 1600,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue,
        ))
        context.translateBy(x: 0, y: 300)
        context.scaleBy(x: 1, y: -1)
        DrawingRenderer().draw(drawing.pages[0], grid: grid, in: context)
        return context
    }

    private func color(_ context: CGContext, _ x: Int, _ y: Int) -> [UInt8] {
        guard let data = context.data else { return [] }
        return (0 ..< 3).map { data.load(fromByteOffset: y * context.bytesPerRow + x * 4 + $0, as: UInt8.self) }
    }

    private func shape(_ kind: String, _ more: String = "") -> String {
        "{\"id\": \"s\", \"type\": \"\(kind)\", \"x\": 100, \"y\": 100, \"width\": 200, \"height\": 100, \"fill\": \"#FF0000\", \"stroke\": \"none\"\(more)}"
    }

    /// An infinite canvas is white everywhere, and every few lines of its grid one is stronger.
    @Test func theGridHasStrongLines() throws {
        let context = try render("", grid: Grid(step: 20, strong: 3))
        func darkness(_ x: Int) -> Int { (x - 1 ... x + 1).map { 765 - color(context, $0, 30).reduce(0) { $0 + Int($1) } }.reduce(0, +) }
        #expect(darkness(30) == 0 && darkness(40) > 0 && darkness(60) > darkness(40) && darkness(80) == darkness(40), "\([30, 40, 60, 80].map(darkness))")
        #expect(color(context, 395, 295) == [255, 255, 255])
    }

    /// The centre is always filled; the top left corner only for shapes that reach into it.
    @Test(arguments: [
        ("rectangle", true),
        ("ellipse", false),
        ("diamond", false),
        ("triangle", false),
        ("parallelogram", false),
        ("cylinder", false),
        ("text", true),
    ])
    func everyKindHasItsOutline(_ kind: String, fillsCorner: Bool) throws {
        let context = try render(shape(kind))
        #expect(color(context, 200, 150) == [255, 0, 0])
        #expect(color(context, 102, 102) == (fillsCorner ? [255, 0, 0] : [255, 255, 255]))
        #expect(color(context, 50, 50) == [255, 255, 255])
        #expect(color(context, 200, 90) == [255, 255, 255] && color(context, 200, 210) == [255, 255, 255], "nothing sticks out of the frame")
    }

    @Test func transparencyAndRotationAreDrawn() throws {
        let half = try color(render(shape("rectangle").replacing("#FF0000", with: "#FF000080")), 200, 150)
        #expect(half[0] == 255 && (126 ... 128).contains(half[1]))
        let turned = try render(shape("rectangle", ", \"rotation\": 90"))
        #expect(color(turned, 200, 60) == [255, 0, 0] && color(turned, 110, 150) == [255, 255, 255])
    }

    @Test func connectorsAreDrawnWithTheirArrow() throws {
        let link = ##"{"id": "c", "type": "connector", "from": {"point": [20, 20]}, "to": {"point": [200, 20]}, "stroke": "#0000FF", "strokeWidth": 2}"##
        let context = try render(link)
        #expect(color(context, 100, 20)[2] == 255 && color(context, 100, 20)[0] < 50)
        #expect(color(context, 190, 22)[0] < 50, "the arrowhead is wider than the line")
        #expect(color(context, 100, 24) == [255, 255, 255] && color(context, 203, 20) == [255, 255, 255])
    }

    @Test func storedValuesAreUsedAndMissingOnesReported() {
        let data = #""data": [{"alias": "m", "path": "gone.json", "values": {"bad": "\\frac{", "n": "5"}}], "#
        func check(_ text: String) -> [DrawingIssue] {
            let file = String(decoding: file(box("a", text: "\"\(text)\"")), as: UTF8.self)
            return DrawingChecker.check(Array(file.replacing("\"pages\"", with: data + "\"pages\"").utf8))
        }
        #expect(check("%m.n% $x^%m.n% + %m.bad%$ and 5% %x.y%") == [])
        let issues = check("%m.x% $%m.x%$")
        #expect(issues.map(\.severity) == [.warning])
        #expect(issues.first?.message.contains("%m.x%") == true)
    }
}
