import CoreText
import DevDrawCore
@testable import DevDrawRender
import Foundation
import Testing

@MainActor
struct LabelFontTests {
    private func name(_ font: LabelFont, bold: Bool = false, italic: Bool = false) -> String {
        DrawingFonts.font(font, size: 12, bold: bold, italic: italic).fontName
    }

    /// Anything else than zero is rounded on macOS and not on iPadOS.
    @Test func noFontHasLineMetricsOfItsOwn() {
        for font in LabelFont.bundled + LabelFonts.system {
            for (bold, italic) in [(false, false), (true, false), (false, true), (true, true)] {
                let found = DrawingFonts.font(font, size: 100, bold: bold, italic: italic)
                #expect(found.ascender == 0 && found.descender == 0 && found.leading == 0, "\(found.fontName)")
            }
        }
    }

    @Test func fontsOfTheSystemAreFoundWithTheirFaces() throws {
        let courier = try #require(LabelFont(rawValue: "Courier New"))
        #expect(LabelFonts.system.contains(courier))
        #expect(name(courier) == "CourierNewPSMT" && name(courier, bold: true, italic: true) == "CourierNewPS-BoldItalicMT")
        #expect(DrawingFonts.lineMetrics(courier, bold: false).ascent > 0.5)
    }

    @Test func interStandsInForAMissingFont() throws {
        let missing = try #require(LabelFont(rawValue: "Not A Font At All"))
        #expect(!LabelFonts.isAvailable(missing) && name(missing, bold: true) == "Inter-Bold")
        let text =
            #"{"format": "devdraw", "version": 1, "pages": [{"id": "p", "objects": [{"id": "a", "type": "rectangle", "x": 0, "y": 0, "width": 99, "height": 50, "font": "Not A Font At All", "text": "x"}]}]}"# // swiftlint:disable:this line_length
        let issues = DrawingChecker.check(Array(text.utf8))
        #expect(issues.count == 1 && issues[0].severity == .warning && issues[0].message.contains("Not A Font At All"))
        LabelFonts.reload()
        #expect(!LabelFonts.isAvailable(missing) && LabelFonts.isAvailable(.latinModernRoman))
    }

    @Test func everyBundledFaceIsThere() {
        for font in LabelFont.bundled {
            let names = [(false, false), (true, false), (false, true), (true, true)].map { name(font, bold: $0.0, italic: $0.1) }
            #expect(Set(names).count == 4 && (font == .inter || !names.contains { $0.hasPrefix("Inter") }), "\(names)")
        }
    }

    /// Whatever is installed on the Mac that runs this: a font that is offered must also be shown.
    @Test func everyFontOnOfferCanBeUsed() {
        for font in LabelFonts.added() { #expect(LabelFonts.isAvailable(font), "\(font.rawValue)") }
    }

    @Test func fontsWithoutWindowsMetricsWork() throws {
        let font = CTFontCreateWithName("CourierNewPSMT" as CFString, 10, nil)
        var bytes = try [UInt8](#require(FontFile.data(of: font)))
        let tag = try #require(bytes.firstRange(of: Array("OS/2".utf8)))
        bytes.replaceSubrange(tag, with: Array("zzzz".utf8))
        let flattened = try #require(FontFile.withoutLineMetrics(Data(bytes)))
        let descriptor = try #require(CTFontManagerCreateFontDescriptorFromData(flattened as CFData))
        #expect(CTFontGetAscent(CTFontCreateWithFontDescriptor(descriptor, 100, nil)) == 0)
    }

    /// The table comes from files that people add, so nothing in it can be relied on.
    @Test func damagedOutlinesAreLeftAlone() {
        var random = SystemRandomNumberGenerator()
        for length in 0 ..< 400 {
            let table = (0 ..< length).map { _ in UInt8.random(in: 0 ... 40, using: &random) }
            #expect(CFFTable.withoutBounds(table).count == length)
        }
        // Header, no names, one dictionary with the box 1 2 -300 1000.
        let table: [UInt8] = [1, 0, 4, 1, 0, 0, 0, 1, 1, 1, 8, 140, 141, 251, 192, 250, 124, 5]
        #expect(CFFTable.withoutBounds(table) == [1, 0, 4, 1, 0, 0, 0, 1, 1, 1, 8, 139, 139, 139, 30, 0, 0x0F, 5])
    }
}
