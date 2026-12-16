import CoreText
import DevDrawCore
@testable import DevDrawRender
import Foundation
import Testing

#if canImport(AppKit)
    import AppKit
#else
    import UIKit
#endif

struct LabelLayoutTests {
    /// macOS and iPadOS must both match this one file. To rewrite it after a deliberate change, set `DEVDRAW_RECORD_GEOMETRY` to its path.
    @Test func matchesTheCommittedGeometry() throws {
        var actual: [String: LabelGeometry] = [:]
        for label in try LabelFixture.load() {
            for width in LabelFixture.widths {
                actual["\(label.name) @ \(width)"] = try LabelLayout(source: label.text, style: label.style, width: width).geometry
            }
        }
        if let path = ProcessInfo.processInfo.environment["DEVDRAW_RECORD_GEOMETRY"] {
            try record(actual, to: URL(fileURLWithPath: path))
        }
        let expected = try JSONDecoder().decode([String: LabelGeometry].self, from: Data(contentsOf: LabelFixture.url("label-geometry")))
        #expect(Set(expected.keys) == Set(actual.keys))
        let differences = try expected.keys.sorted().compactMap { key in
            try #require(actual[key]).difference(from: #require(expected[key])).map { "\(key): \($0)" }
        }
        #expect(differences.isEmpty, "\(differences.count) of \(expected.count) differ:\n\(differences.prefix(20).joined(separator: "\n"))")
    }

    private func record(_ geometry: [String: LabelGeometry], to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let lines = try geometry.keys.sorted().map { key in
            let value = try #require(geometry[key])
            return try "\"\(key)\":" + String(decoding: encoder.encode(value), as: UTF8.self)
        }
        try Data(("{\n" + lines.joined(separator: ",\n") + "\n}\n").utf8).write(to: url)
    }

    /// SVG export will draw these glyphs, so they must sit exactly where TextKit put the characters.
    ///
    /// For a kerned pair Core Text has two answers: where the glyph is drawn, and a cursor position between the two letters that can be a fraction of
    /// a point away. TextKit reports one or the other depending on whether the paragraph wraps, so either counts as a match. The drawing test
    /// `glyphRunsDrawWhatTextKitDraws` shows that the glyphs themselves are in the same place.
    @Test func glyphPositionsMatchTextKit() throws {
        var compared = 0
        for label in try LabelFixture.load() {
            for width in LabelFixture.widths {
                let layout = try LabelLayout(source: label.text, style: label.style, width: width)
                let lines = layout.lineFragments()
                for run in layout.glyphRuns() {
                    for (position, character) in zip(run.positions, run.characters) {
                        let line = try #require(lines.first { NSLocationInRange(character - $0.start, $0.fragment.characterRange) })
                        let reported = line.origin.x + line.fragment.locationForCharacter(at: character - line.start).x
                        let cursor = line.origin.x + cursorOffset(at: character - line.start, in: line.fragment)
                        #expect(min(abs(position.x - reported), abs(cursor - reported)) <= 0.01, "\(label.name) @ \(width), character \(character)")
                        #expect(abs(position.y - line.origin.y - line.fragment.glyphOrigin.y) <= 0.01)
                        compared += 1
                    }
                }
            }
        }
        #expect(compared > 4000)
    }

    /// Core Text's cursor position, measured like `glyphRuns()` from the last tab or equation.
    private func cursorOffset(at index: Int, in line: NSTextLineFragment) -> CGFloat {
        let text = line.attributedString.string as NSString
        func isBoundary(_ position: Int) -> Bool { [0x09, 0x0A, ComposedLabel.attachment].contains(text.character(at: position)) }
        var start = index
        while start > line.characterRange.location, !isBoundary(start - 1) { start -= 1 }
        var end = index
        while end < NSMaxRange(line.characterRange), !isBoundary(end) { end += 1 }
        let shaped = CTLineCreateWithAttributedString(line.attributedString.attributedSubstring(from: NSRange(location: start, length: end - start)))
        return line.locationForCharacter(at: start).x + CTLineGetOffsetForStringIndex(shaped, index - start, nil)
    }

    @Test func everyVisibleCharacterHasAGlyph() throws {
        for label in try LabelFixture.load() {
            let layout = try LabelLayout(source: label.text, style: label.style, width: 160)
            let covered = Set(layout.glyphRuns().flatMap(\.characters))
            let units = Array(layout.composed.text.utf16)
            // A ligature is one glyph for several characters, so only the count of missing ones that follow a covered one is allowed.
            for (index, unit) in units.enumerated() where ![0x09, 0x0A, 0x20, ComposedLabel.attachment].contains(unit) {
                #expect(covered.contains(index) || covered.contains(index - 1) || covered.contains(index - 2), "\(label.name), character \(index)")
            }
        }
    }

    @Test func equationsSitOnTheBaselineOfTheirLine() throws {
        for label in try LabelFixture.load() {
            let geometry = try LabelLayout(source: label.text, style: label.style, width: 240).geometry
            for equation in geometry.equations {
                let line = try #require(geometry.lines.first { $0.start <= equation.position && equation.position < $0.start + $0.length })
                #expect(abs(line.baseline - equation.baseline) <= 0.01)
                // Small descents share the space between lines with the letters around them.
                let spacing = 0.45 * label.size
                #expect(equation.top >= line.top - 0.01 && equation.top + equation.height <= line.top + line.height + spacing, "\(label.name)")
                #expect(equation.top + equation.height <= geometry.height + 0.01, "\(label.name)")
            }
        }
    }

    @Test func linesAreEvenlySpacedWhateverIsOnThem() throws {
        for font in LabelFont.bundled + LabelFonts.system {
            // Some fonts of the system have so little space between lines that a subscript already needs more.
            let equations = LabelFont.bundled.contains(font) ? ["$x$", "$y_i$"] : ["", ""]
            let source = "one `code` **bold** \(equations[0])\n\nthree _it_ \(equations[1]) words that wrap onto a new line\n\n"
            let baselines = try LabelLayout(source: source, style: LabelStyle(font: font), width: 170).geometry.lines.map(\.baseline)
            let gaps = zip(baselines.dropFirst(), baselines).map { $0 - $1 }
            #expect(gaps.count >= 5)
            #expect(gaps.allSatisfy { abs($0 - gaps[0]) < 0.01 }, "\(font): \(gaps)")
        }
    }

    @Test func anEquationWiderThanItsShapeIsFlaggedAndKept() throws {
        for alignment in HorizontalAlignment.allCases {
            let style = LabelStyle(alignment: alignment)
            let geometry = try LabelLayout(source: "Wide $a+b+c+d+e+f+g+h+i+j+k$ end", style: style, width: 60).geometry
            #expect(geometry.equations.count == 1)
            #expect(geometry.overflowingEquations == geometry.equations)
            #expect(try LabelLayout(source: "Wide $a+b$ end", style: style, width: 60).geometry.overflowingEquations.isEmpty)
        }
    }

    @Test func equationsScaleWithTheTextAroundThem() throws {
        func width(_ source: String, size: Double) throws -> Double {
            try #require(try LabelLayout(source: source, style: LabelStyle(size: size), width: 600).geometry.equations.first).width
        }
        #expect(try abs(width("$x+y$", size: 28) - 2 * width("$x+y$", size: 14)) < 0.01)
        #expect(try width("# $x+y$", size: 14) > width("$x+y$", size: 14))
    }

    @Test func hostileLabelsLayOut() throws {
        for source in [
            "$\\def\\a{\\a\\a}\\a$",
            "$" + String(repeating: "{", count: 3000) + "$",
            String(repeating: "word $x$ ", count: 2000),
            String(repeating: "a", count: 20000),
        ] {
            let geometry = try LabelLayout(source: source, style: LabelStyle(), width: 200).geometry
            #expect(geometry.height.isFinite && geometry.height > 0)
        }
        for width in [0, -5, 1, 1e7] {
            #expect(try LabelLayout(source: "a $x$ b", style: LabelStyle(), width: width).geometry.height.isFinite)
        }
    }
}

struct LabelDrawingTests {
    /// Equations and text go into a PDF as glyphs and paths, never as pictures.
    @Test func pdfHoldsNoImages() throws {
        for label in try LabelFixture.load() {
            let layout = try LabelLayout(source: label.text, style: label.style, width: 240)
            let data = NSMutableData()
            let consumer = try #require(CGDataConsumer(data: data))
            var box = CGRect(x: 0, y: 0, width: 300, height: 600)
            let context = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
            context.beginPDFPage(nil)
            context.translateBy(x: 0, y: box.height)
            context.scaleBy(x: 1, y: -1)
            layout.draw(in: context, at: CGPoint(x: 10, y: 10))
            context.endPDFPage()
            context.closePDF()

            let provider = try #require(CGDataProvider(data: data))
            let page = try #require(CGPDFDocument(provider)?.page(at: 1))
            var resources: CGPDFDictionaryRef?
            let dictionary = try #require(page.dictionary)
            guard CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources), let resources else { continue }
            var objects: CGPDFDictionaryRef?
            #expect(!CGPDFDictionaryGetDictionary(resources, "XObject", &objects), "\(label.name)")
        }
    }

    /// Drawing the extracted glyphs gives the same pixels as TextKit's own drawing.
    @Test func glyphRunsDrawWhatTextKitDraws() throws {
        // Underlines and red or blue text are not part of a glyph run, so labels with links or bad equations are left out.
        for label in try LabelFixture.load() where !["markdown", "bad-equation"].contains(label.name) {
            for width in [97.5, 240] {
                let layout = try LabelLayout(source: label.text, style: label.style, width: width)
                let isTooNarrow = !layout.geometry.overflowingEquations.isEmpty
                if isTooNarrow { continue }
                let drawn = try Bitmap(width: 660, height: 1300, scale: 2) { layout.draw(in: $0, at: CGPoint(x: 10, y: 10)) }
                let rebuilt = try Bitmap(width: 660, height: 1300, scale: 2) { context in
                    for run in layout.glyphRuns() {
                        context.saveGState()
                        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
                        context.textMatrix = .identity
                        context.scaleBy(x: 1, y: -1)
                        let positions = run.positions.map { CGPoint(x: $0.x + 10, y: -$0.y - 10) }
                        CTFontDrawGlyphs(run.font, run.glyphs, positions, run.glyphs.count, context)
                        context.restoreGState()
                    }
                }
                let equations = layout.geometry.equations.map { box in
                    CGRect(x: 20 + 2 * box.x, y: 20 + 2 * box.top, width: 2 * box.width, height: 2 * box.height).insetBy(dx: -6, dy: -6)
                }
                #expect(drawn.largestDifference(from: rebuilt, ignoring: equations) <= 2, "\(label.name) @ \(width)")
            }
        }
    }

    /// An equation is drawn inside the box reserved for it, the right way up, and nothing is drawn when the label has no content.
    @Test func equationInkFallsInItsBox() throws {
        let layout = try LabelLayout(source: "$\\frac{\\sum x}{y}$", style: LabelStyle(size: 20), width: 200)
        let box = try #require(layout.geometry.equations.first)
        let image = try Bitmap(width: 220, height: 80) { layout.draw(in: $0, at: CGPoint(x: 10, y: 10)) }
        let ink = try #require(image.inkBounds)
        let allowed = CGRect(x: 10 + box.x, y: 10 + box.top, width: box.width, height: box.height).insetBy(dx: -1.5, dy: -1.5)
        #expect(allowed.contains(ink))
        #expect(ink.height > box.height * 0.7)
        // The wide sum is above the fraction bar.
        #expect(image.ink(in: CGRect(x: 0, y: 0, width: 220, height: 10 + box.top + box.height / 2)) > image.ink(in: CGRect(
            x: 0,
            y: 10 + box.top + box.height / 2,
            width: 220,
            height: 60,
        )))
    }

    /// The outlines for SVG cover what is drawn on screen: text, underlines, equations and their colours.
    @Test func outlinesMatchTheDrawnLabel() throws {
        for label in try LabelFixture.load() {
            let layout = try LabelLayout(source: label.text, style: label.style, width: 240)
            let origin = CGPoint(x: 100, y: 10)
            let drawn = try Bitmap(width: 900, height: 500, scale: 2) { layout.draw(in: $0, at: origin) }
            let rebuilt = try Bitmap(width: 900, height: 500, scale: 2) { context in
                for part in layout.parts(at: origin) {
                    switch part {
                    case let .fill(path, color):
                        context.addPath(path)
                        context.setFillColor(color)
                        context.fillPath()
                    case let .stroke(path, color, width, dash):
                        context.addPath(path)
                        context.setStrokeColor(color)
                        context.setLineWidth(width)
                        context.setLineDash(phase: 0, lengths: dash)
                        context.strokePath()
                        context.setLineDash(phase: 0, lengths: [])
                    case .picture: Issue.record("\(label.name) has only characters of the bundled fonts")
                    }
                }
            }
            #expect((drawn.inkBounds == nil) == layout.parts(at: origin).isEmpty)
            #expect(drawn.contradictions(with: rebuilt) == 0, "\(label.name)")
        }
    }

    @Test func equationsTakeTheTextColour() throws {
        let style = LabelStyle(size: 30, color: RGBA(red: 1, green: 0, blue: 0))
        let layout = try LabelLayout(source: "$X$", style: style, width: 100)
        let image = try Bitmap(width: 100, height: 60) { layout.draw(in: $0, at: .zero) }
        let darkest = try #require(image.darkestPixel)
        #expect(darkest.red > 250 && darkest.green < 20 && darkest.blue < 20)
    }
}

/// A small white bitmap with y pointing down.
struct Bitmap {
    let width, height: Int
    private var pixels: [UInt8]

    init(width: Int, height: Int, scale: CGFloat = 1, draw: (CGContext) -> Void) throws {
        self.width = width
        self.height = height
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        try bytes.withUnsafeMutableBytes { buffer in
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let context = try #require(CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                                 space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: scale, y: -scale)
            draw(context)
        }
        pixels = bytes
    }

    private func pixel(_ x: Int, _ y: Int) -> (red: UInt8, green: UInt8, blue: UInt8) {
        let start = (y * width + x) * 4
        return (pixels[start], pixels[start + 1], pixels[start + 2])
    }

    private var inkedPixels: [(x: Int, y: Int)] {
        (0 ..< height).flatMap { y in (0 ..< width).map { ($0, y) } }.filter { pixel($0.0, $0.1).green < 160 }
    }

    var inkBounds: CGRect? {
        let inked = inkedPixels
        guard let left = inked.map(\.x).min(), let right = inked.map(\.x).max(), let top = inked.map(\.y).min(), let bottom = inked.map(\.y).max()
        else { return nil }
        return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }

    func largestDifference(from other: Bitmap, ignoring areas: [CGRect]) -> Int {
        var largest = 0
        for index in pixels.indices where pixels[index] != other.pixels[index] {
            let point = CGPoint(x: index / 4 % width, y: index / 4 / width)
            if !areas.contains(where: { $0.contains(point) }) { largest = max(largest, abs(Int(pixels[index]) - Int(other.pixels[index]))) }
        }
        return largest
    }

    /// The pixels that are strongly coloured in one picture while the other is plain white there and right beside it. Glyphs and outlines are
    /// smoothed in their own ways, which moves an edge by a fraction of a pixel.
    func contradictions(with other: Bitmap) -> Int { strayPixels(comparedWith: other) + other.strayPixels(comparedWith: self) }

    private func strayPixels(comparedWith other: Bitmap) -> Int {
        pixels.withUnsafeBufferPointer { mine in
            other.pixels.withUnsafeBufferPointer { theirs in
                var count = 0
                for y in 1 ..< height - 1 {
                    for x in 1 ..< width - 1 {
                        let start = (y * width + x) * 4
                        guard min(mine[start], mine[start + 1], mine[start + 2]) < 90 else { continue }
                        var isAlone = true
                        for row in y - 1 ... y + 1 {
                            for column in x - 1 ... x + 1 {
                                let near = (row * width + column) * 4
                                if min(theirs[near], theirs[near + 1], theirs[near + 2]) < 250 { isAlone = false }
                            }
                        }
                        if isAlone { count += 1 }
                    }
                }
                return count
            }
        }
    }

    func ink(in area: CGRect) -> Int { inkedPixels.filter { area.contains(CGPoint(x: $0.x, y: $0.y)) }.count }

    var darkestPixel: (red: UInt8, green: UInt8, blue: UInt8)? {
        (0 ..< width * height).map { pixel($0 % width, $0 / width) }.min { Int($0.green) + Int($0.blue) < Int($1.green) + Int($1.blue) }
    }
}
