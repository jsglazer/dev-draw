import CoreText
import DevDrawCore
import DevDrawMath
import Foundation

#if canImport(AppKit)
    import AppKit
#else
    import UIKit
#endif

/// A label laid out for drawing. Laid out at 100%; zoom is a transform on the context, so it never changes a line break.
public final class LabelLayout {
    public let composed: ComposedLabel
    public let geometry: LabelGeometry
    private let style: LabelStyle
    private let system: LabelTextSystem

    public init(_ composed: ComposedLabel, style: LabelStyle, width: CGFloat) {
        self.composed = composed
        self.style = style
        system = LabelTextSystem(width: width)
        let text = LabelTextBuilder(style: style).attributedString(for: composed)
        let contentStorage = system.contentStorage
        contentStorage.performEditingTransaction { contentStorage.textStorage?.setAttributedString(text) }
        geometry = system.geometry()
    }

    /// Lays out a label's source as it looks when it is not being edited.
    public convenience init(source: String, variables: LabelVariables = .none, style: LabelStyle, width: CGFloat) throws(LabelError) {
        try self.init(ComposedLabel(ParsedLabel(source, variables), canTypeset: LabelTextBuilder.canTypeset), style: style, width: width)
    }

    /// Draws the label into a context whose y axis points down.
    public func draw(in context: CGContext, at origin: CGPoint) {
        #if canImport(AppKit)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            defer { NSGraphicsContext.restoreGraphicsState() }
        #else
            UIGraphicsPushContext(context)
            defer { UIGraphicsPopContext() }
        #endif
        for fragment in system.fragments() {
            let frame = fragment.layoutFragmentFrame
            fragment.draw(at: CGPoint(x: origin.x + frame.minX, y: origin.y + frame.minY), in: context)
        }
    }

    /// The LaTeX of the equation that stands at a position of the displayed text.
    func latex(at position: Int) -> String? {
        for piece in composed.pieces where piece.display.contains(position) {
            if case let .equation(index) = piece.content { return composed.label.equations[index].latex }
        }
        return nil
    }

    /// Characters that the bundled fonts lack, each once, in order of appearance. The system draws them with a font of its own.
    func missingCharacters() -> [Character] {
        // The text storage has already swapped in other fonts where one was needed, so this looks at the text as it was meant.
        let text = LabelTextBuilder(style: style).attributedString(for: composed)
        var found: [Character] = []
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { font, range, _ in
            guard let font = font as? PlatformFont else { return }
            for character in (text.string as NSString).substring(with: range) where !found.contains(character) {
                // The tab, the line break and the place of an equation have no glyph, and need none. Nor do invisible characters.
                let needsGlyph = character.unicodeScalars.contains {
                    ![0x09, 0x0A, UInt32(ComposedLabel.attachment)].contains($0.value) && !$0.properties.isDefaultIgnorableCodePoint
                }
                let units = character.unicodeScalars.filter { !$0.properties.isDefaultIgnorableCodePoint }.flatMap { Array(String($0).utf16) }
                var glyphs = [CGGlyph](repeating: 0, count: units.count)
                if needsGlyph, !CTFontGetGlyphsForCharacters(font as CTFont, units, &glyphs, units.count) { found.append(character) }
            }
        }
        return found
    }

    /// Glyphs that share a font, with their positions on the page.
    public struct GlyphRun {
        public let font: CTFont
        public let glyphs: [CGGlyph]
        /// The left end of each glyph's baseline.
        public let positions: [CGPoint]
        /// The character in the displayed text that each glyph comes from.
        public let characters: [Int]
        let color: CGColor
        /// From the left to the right end of the run, if it is underlined.
        let underline: CGRect?
    }

    /// The text's glyphs, for exporting outlines. Core Text only names the glyphs of lines TextKit has already laid out: each stretch between tabs
    /// and equations starts where TextKit put it.
    public func glyphRuns() -> [GlyphRun] {
        lineFragments().flatMap { line in
            Self.stretches(of: line.fragment).flatMap { Self.glyphRuns(in: $0, of: line) }
        }
    }

    struct PlacedLine {
        let fragment: NSTextLineFragment
        /// The top left corner of the line, in the label's coordinates.
        let origin: CGPoint
        /// Where the line's paragraph starts in the displayed text. The fragment's own character positions count from there.
        let start: Int
    }

    func lineFragments() -> [PlacedLine] {
        system.fragments().flatMap { fragment in
            let frame = fragment.layoutFragmentFrame
            let start = system.layoutManager.offset(from: system.layoutManager.documentRange.location, to: fragment.rangeInElement.location)
            return fragment.textLineFragments.map { line in
                let origin = CGPoint(x: frame.minX + line.typographicBounds.minX, y: frame.minY + line.typographicBounds.minY)
                return PlacedLine(fragment: line, origin: origin, start: start)
            }
        }
    }

    private static func stretches(of line: NSTextLineFragment) -> [NSRange] {
        let text = line.attributedString.string as NSString
        var found: [NSRange] = []
        var start = line.characterRange.location
        for index in line.characterRange.location ..< NSMaxRange(line.characterRange)
            where [0x09, 0x0A, ComposedLabel.attachment].contains(text.character(at: index))
        {
            if index > start { found.append(NSRange(location: start, length: index - start)) }
            start = index + 1
        }
        if NSMaxRange(line.characterRange) > start { found.append(NSRange(location: start, length: NSMaxRange(line.characterRange) - start)) }
        return found
    }

    private static func glyphRuns(in range: NSRange, of placedLine: PlacedLine) -> [GlyphRun] {
        let line = placedLine.fragment
        let placed = line.locationForCharacter(at: range.location)
        let shaped = CTLineCreateWithAttributedString(line.attributedString.attributedSubstring(from: range))
        return (CTLineGetGlyphRuns(shaped) as? [CTRun] ?? []).compactMap { run in
            let count = CTRunGetGlyphCount(run)
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard count > 0, let font = attributes[kCTFontAttributeName] as? PlatformFont else { return nil }
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var offsets = [CGPoint](repeating: .zero, count: count)
            var indices = [CFIndex](repeating: 0, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: 0), &offsets)
            CTRunGetStringIndices(run, CFRange(location: 0, length: 0), &indices)
            let start = CGPoint(x: placedLine.origin.x + placed.x, y: placedLine.origin.y + line.glyphOrigin.y)
            var underline: CGRect?
            if attributes[NSAttributedString.Key.underlineStyle] != nil {
                let width = CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), nil, nil, nil)
                let thickness = CTFontGetUnderlineThickness(font as CTFont)
                underline = CGRect(
                    x: start.x + offsets[0].x, y: start.y - CTFontGetUnderlinePosition(font as CTFont) - thickness / 2, width: width, height: thickness,
                )
            }
            return GlyphRun(
                font: font as CTFont, glyphs: glyphs,
                positions: offsets.map { CGPoint(x: start.x + $0.x, y: start.y - $0.y) },
                characters: indices.map { placedLine.start + range.location + $0 },
                color: (attributes[NSAttributedString.Key.foregroundColor] as? PlatformColor)?.cgColor ?? .make(.black),
                underline: underline,
            )
        }
    }

    // MARK: Outlines

    /// The label as outlines that need no font, in the same place where `draw` puts it.
    func parts(at origin: CGPoint) -> [OutlinePart] {
        let text = glyphRuns().flatMap { run -> [OutlinePart] in
            let path = CGMutablePath()
            var pictures: [OutlinePart] = []
            let isPicture = CTFontGetSymbolicTraits(run.font).contains(.traitColorGlyphs)
            for (glyph, position) in zip(run.glyphs, run.positions) {
                let point = CGPoint(x: origin.x + position.x, y: origin.y + position.y)
                var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: point.x, ty: point.y)
                if isPicture {
                    pictures.append(.picture(run.font, glyph, at: point))
                } else if let outline = CTFontCreatePathForGlyph(run.font, glyph, &flip) {
                    path.addPath(outline)
                }
            }
            let underline = run.underline.map { OutlinePart.fill(CGPath(rect: $0.offsetBy(dx: origin.x, dy: origin.y), transform: nil), run.color) }
            return (path.isEmpty ? [] : [.fill(path, run.color)]) + [underline].compactMap(\.self) + pictures
        }
        let equations = system.fragments().flatMap { fragment -> [OutlinePart] in
            let frame = fragment.layoutFragmentFrame
            return ((fragment as? LabelFragment)?.equations() ?? []).flatMap { placed in
                let start = CGPoint(x: origin.x + frame.minX + placed.frame.minX, y: origin.y + frame.minY + placed.baseline)
                return placed.attachment.math.parts(at: start, fontSize: placed.attachment.fontSize)
            }
        }
        return text + equations
    }
}
