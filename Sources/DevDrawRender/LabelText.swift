import DevDrawCore
import DevDrawMath
import Foundation

#if canImport(AppKit)
    import AppKit
#else
    import UIKit
#endif

/// Stands for one equation in the laid out text. It only reserves space: `LabelFragment` draws the equation itself, as vector outlines.
final class EquationAttachment: NSTextAttachment {
    private struct Identity: Hashable {
        let latex: String
        let isDisplay: Bool
        let fontSize: CGFloat
        let color: MathColor
        let line: LineSpace
    }

    /// Space above and below a display equation, in ems.
    private static let displayMargin = 0.3

    private let identity: Identity
    let math: MathLayout
    var fontSize: CGFloat { identity.fontSize }

    /// - Parameter line: the space every line of the paragraph has anyway. The equation asks for at least that above the baseline, and below it only
    ///   for what sticks out further, so a small equation leaves the line spacing unchanged.
    init(equation: Equation, math: MathLayout, fontSize: CGFloat, color: MathColor, line: LineSpace) {
        identity = Identity(latex: equation.latex, isDisplay: equation.isDisplay, fontSize: fontSize, color: color, line: line)
        self.math = math
        super.init(data: nil, ofType: nil)
        // Without an image the system draws its own "missing file" icon.
        image = PlatformImage()
        let margin = equation.isDisplay ? Self.displayMargin * fontSize : 0
        let above = max(math.height * fontSize + margin, line.above)
        let below = max(math.depth * fontSize + margin - line.below, 0)
        bounds = CGRect(x: 0, y: -below, width: math.width * fontSize, height: above + below)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { nil }

    override func attachmentBounds(
        for _: [NSAttributedString.Key: Any], location _: any NSTextLocation, textContainer _: NSTextContainer?,
        proposedLineFragment _: CGRect, position _: CGPoint,
    ) -> CGRect { bounds }

    /// Equal attachments need no new layout, so typing next to an equation leaves it alone.
    override func isEqual(_ object: Any?) -> Bool { (object as? EquationAttachment)?.identity == identity }
    override var hash: Int { identity.hashValue }
}

#if canImport(AppKit)
    typealias PlatformImage = NSImage
#else
    typealias PlatformImage = UIImage
#endif

/// The space a line of text has above and below its baseline, in points.
struct LineSpace: Hashable {
    let above, below: CGFloat
}

/// Turns composed text into the attributed string that TextKit lays out. The editor and the canvas both use this one.
public struct LabelTextBuilder {
    private static let mathScale = 1.21 // KaTeX's own default, which matches its x-height to ordinary text fonts.
    private static let codeScale = 0.92
    private static let linkColor = RGBA(red: 0.043, green: 0.341, blue: 0.816)
    private static let errorColor = RGBA(red: 0.78, green: 0.11, blue: 0.11)
    private static let markerOpacity = 0.45

    private let style: LabelStyle

    public init(style: LabelStyle) { self.style = style }

    public static func canTypeset(_ equation: Equation) -> Bool {
        MathTypesetter.canTypeset(equation.latex, isDisplay: equation.isDisplay)
    }

    /// Why an equation cannot be typeset, or nil if it can.
    static func problem(with equation: Equation) -> String? {
        do {
            _ = try MathTypesetter.layout(equation.latex, isDisplay: equation.isDisplay, color: MathColor(red: 0, green: 0, blue: 0, alpha: 1))
            return nil
        } catch { return error.message }
    }

    public func attributedString(for composed: ComposedLabel) -> NSAttributedString {
        let result = NSMutableAttributedString(string: composed.text)
        for paragraph in composed.paragraphs where !paragraph.display.isEmpty {
            result.addAttributes(baseAttributes(for: paragraph.kind), range: NSRange(paragraph.display))
        }
        var paragraphs = composed.paragraphs[...]
        for piece in composed.pieces {
            // A piece of text can run across paragraphs, whose font sizes differ.
            while let first = paragraphs.first, first.display.upperBound <= piece.display.lowerBound { paragraphs.removeFirst() }
            for paragraph in paragraphs {
                let range = piece.display.clamped(to: paragraph.display)
                if range.isEmpty { break }
                switch piece.content {
                case let .text(run), let .variable(_, run): result.addAttributes(attributes(for: run, in: paragraph.kind), range: NSRange(range))
                case let .equation(index):
                    if let attachment = attachment(for: composed.label.equations[index], in: paragraph.kind) {
                        result.addAttribute(.attachment, value: attachment, range: NSRange(range))
                    }
                case .insertedBreak: break
                case .anchor:
                    // Not every bundled font gives this character zero width; Inter does.
                    result.addAttribute(.font, value: DrawingFonts.font(.inter, size: style.size), range: NSRange(range))
                }
            }
        }
        return result
    }

    /// What text typed into an empty label looks like.
    public var typingAttributes: [NSAttributedString.Key: Any] {
        baseAttributes(for: .line(.body))
    }

    // MARK: Attributes

    private func fontSize(in kind: ParagraphKind) -> CGFloat {
        guard case let .line(.heading(level)) = kind else { return style.size }
        let scales = [1.6, 1.4, 1.2, 1.1, 1, 1]
        return style.size * scales[min(max(level, 1), scales.count) - 1]
    }

    /// Every line of a paragraph has the same height unless an equation is taller, whatever mix of bold and code is on it.
    private func lineSpace(in kind: ParagraphKind) -> LineSpace {
        let metrics = DrawingFonts.lineMetrics(style.font, bold: isHeading(kind))
        return LineSpace(above: metrics.ascent * fontSize(in: kind), below: metrics.descent * fontSize(in: kind))
    }

    private func isHeading(_ kind: ParagraphKind) -> Bool {
        if case .line(.heading) = kind { true } else { false }
    }

    private func baseAttributes(for kind: ParagraphKind) -> [NSAttributedString.Key: Any] {
        [
            .font: DrawingFonts.font(style.font, size: fontSize(in: kind), bold: isHeading(kind)),
            .foregroundColor: PlatformColor(style.color),
            .paragraphStyle: paragraphStyle(for: kind),
        ]
    }

    private func attributes(for run: RunStyle, in kind: ParagraphKind) -> [NSAttributedString.Key: Any] {
        guard !run.isEmpty else { return [:] }
        let isMono = !run.isDisjoint(with: [.code, .mathSource])
        let size = fontSize(in: kind) * (isMono ? Self.codeScale : 1)
        var attributes: [NSAttributedString.Key: Any] = [
            .font: DrawingFonts.font(isMono ? .jetBrainsMono : style.font, size: size,
                                     bold: isHeading(kind) || run.contains(.bold), italic: run.contains(.italic)),
        ]
        var color = run.contains(.link) ? Self.linkColor : style.color
        if !run.isDisjoint(with: [.mathError, .missing]) { color = Self.errorColor }
        if run.contains(.marker) { color.alpha *= Self.markerOpacity }
        attributes[.foregroundColor] = PlatformColor(color)
        if !run.isDisjoint(with: [.link, .mathError]) {
            attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        return attributes
    }

    private func attachment(for equation: Equation, in kind: ParagraphKind) -> EquationAttachment? {
        let color = MathColor(red: style.color.red, green: style.color.green, blue: style.color.blue, alpha: style.color.alpha)
        guard let math = try? MathTypesetter.layout(equation.latex, isDisplay: equation.isDisplay, color: color) else { return nil }
        return EquationAttachment(equation: equation, math: math, fontSize: fontSize(in: kind) * Self.mathScale, color: color, line: lineSpace(in: kind))
    }

    /// Every property that differs between macOS and iOS by default is set here.
    private func paragraphStyle(for kind: ParagraphKind) -> NSParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        paragraph.baseWritingDirection = .leftToRight
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineBreakStrategy = []
        paragraph.hyphenationFactor = 0
        paragraph.tabStops = []
        paragraph.alignment = switch style.alignment {
        case .left: .left
        case .center: .center
        case .right: .right
        }
        // The fonts report no height of their own (see `FontFile.withoutLineMetrics`), so these two set where each baseline goes.
        let space = lineSpace(in: kind)
        // TextKit adds the spacing above every line but the first; `LabelTextSystem.geometry` adds it below the last.
        paragraph.minimumLineHeight = space.above
        paragraph.lineSpacing = space.below
        let em = style.size
        switch kind {
        case .displayEquation: paragraph.alignment = .center
        case let .line(.bullet(level)): setListIndent(paragraph, level: level, gap: 1.2 * em)
        case let .line(.numbered(level, digits)): setListIndent(paragraph, level: level, gap: (0.8 + 0.65 * Double(digits)) * em)
        case .line: break
        }
        return paragraph
    }

    /// Lists are always set from the left: a centred or right-aligned hanging indent has no sensible meaning.
    private func setListIndent(_ paragraph: NSMutableParagraphStyle, level: Int, gap: CGFloat) {
        let start = CGFloat(level) * 1.4 * style.size
        paragraph.alignment = .left
        paragraph.firstLineHeadIndent = start
        paragraph.headIndent = start + gap
        paragraph.tabStops = [NSTextTab(textAlignment: .left, location: start + gap)]
        paragraph.defaultTabInterval = gap
    }
}

extension PlatformColor {
    convenience init(_ color: RGBA) {
        #if canImport(AppKit)
            self.init(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
        #else
            self.init(red: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
        #endif
    }
}
