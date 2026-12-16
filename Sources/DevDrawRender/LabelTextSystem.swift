import CoreText
import DevDrawCore
import Foundation

#if canImport(AppKit)
    import AppKit
#else
    import UIKit
#endif

/// The one TextKit 2 stack that lays out label text.
///
/// The canvas and exporters draw straight from it (`LabelLayout`). The editor puts the same stack behind its text view. No other code in DevDraw
/// breaks lines, measures text or decides its height.
public final class LabelTextSystem: NSObject, NSTextLayoutManagerDelegate {
    public let contentStorage = NSTextContentStorage()
    public let layoutManager: NSTextLayoutManager = LabelLayoutManager()
    public let container: NSTextContainer

    public init(width: CGFloat) {
        // TextKit also takes a height of 0 as unlimited, but UITextView then moves every tap to the first line.
        container = LabelTextContainer(size: CGSize(width: max(width, 1), height: 10_000_000))
        super.init()
        container.lineFragmentPadding = 0
        container.lineBreakMode = .byWordWrapping
        container.maximumNumberOfLines = 0
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        layoutManager.usesFontLeading = true
        layoutManager.usesHyphenation = false
        layoutManager.textContainer = container
        layoutManager.delegate = self
        contentStorage.addTextLayoutManager(layoutManager)
    }

    public func textLayoutManager(
        _: NSTextLayoutManager, textLayoutFragmentFor _: any NSTextLocation, in textElement: NSTextElement,
    ) -> NSTextLayoutFragment {
        LabelFragment(textElement: textElement, range: textElement.elementRange)
    }

    /// The paragraphs, laid out, from top to bottom.
    func fragments() -> [NSTextLayoutFragment] {
        var found: [NSTextLayoutFragment] = []
        layoutManager.enumerateTextLayoutFragments(
            from: layoutManager.documentRange.location, options: [.ensuresLayout],
        ) { found.append($0); return true }
        return found
    }

    private var spaceBelowLastLine: CGFloat {
        guard let text = contentStorage.textStorage, text.length > 0 else { return 0 }
        return (text.attribute(.paragraphStyle, at: text.length - 1, effectiveRange: nil) as? NSParagraphStyle)?.lineSpacing ?? 0
    }

    /// Measures the finished layout.
    public func geometry() -> LabelGeometry {
        var lines: [LabelGeometry.Line] = []
        var equations: [LabelGeometry.EquationBox] = []
        for fragment in fragments() {
            let frame = fragment.layoutFragmentFrame
            let start = layoutManager.offset(from: layoutManager.documentRange.location, to: fragment.rangeInElement.location)
            for line in fragment.textLineFragments {
                let box = line.typographicBounds
                lines.append(.init(
                    start: start + line.characterRange.location, length: line.characterRange.length,
                    x: frame.minX + box.minX, top: frame.minY + box.minY, width: box.width, height: box.height,
                    baseline: frame.minY + box.minY + line.glyphOrigin.y,
                ))
            }
            for placed in (fragment as? LabelFragment)?.equations() ?? [] {
                equations.append(.init(
                    position: start + placed.offset, x: frame.minX + placed.frame.minX, top: frame.minY + placed.frame.minY,
                    width: placed.frame.width, height: placed.frame.height, baseline: frame.minY + placed.baseline,
                ))
            }
        }
        let bottom = lines.last.map { $0.top + $0.height } ?? 0
        return LabelGeometry(width: container.size.width, height: bottom + spaceBelowLastLine, lines: lines, equations: equations)
    }
}

/// Moves selection highlights and the cursor down to cover the letters.
///
/// The fonts report no descent (see `FontFile.withoutLineMetrics`), so TextKit ends each highlight at the baseline and puts the space for descenders
/// into the highlight of the next line.
private final class LabelLayoutManager: NSTextLayoutManager {
    override func enumerateTextSegments(
        in range: NSTextRange, type: NSTextLayoutManager.SegmentType, options: NSTextLayoutManager.SegmentOptions,
        using block: (NSTextRange?, CGRect, CGFloat, NSTextContainer) -> Bool,
    ) {
        guard type == .selection else { return super.enumerateTextSegments(in: range, type: type, options: options, using: block) }
        let start = offset(from: documentRange.location, to: range.location)
        let text = (textContentManager as? NSTextContentStorage)?.textStorage
        let style = text.flatMap { start < $0.length ? $0.attribute(.paragraphStyle, at: start, effectiveRange: nil) as? NSParagraphStyle : nil }
        let depth = style?.lineSpacing ?? 0
        super.enumerateTextSegments(in: range, type: type, options: options) { range, frame, baseline, container in
            block(range, frame.offsetBy(dx: 0, dy: depth), baseline - depth, container)
        }
    }
}

/// A column of fixed width and unlimited height.
///
/// `UITextView` resizes its container to its own frame, whatever the tracking flags say, and text below the frame would then not be laid out. A label
/// works the other way round: the text decides the height and the view follows. So later changes of size are ignored.
private final class LabelTextContainer: NSTextContainer {
    private let fixedSize: CGSize

    override init(size: CGSize) {
        fixedSize = size
        super.init(size: size)
    }

    required init(coder: NSCoder) {
        fixedSize = .zero
        super.init(coder: coder)
    }

    override var size: CGSize {
        get { super.size }
        set { if newValue != fixedSize { super.size = fixedSize } }
    }
}

/// Where everything in a label ended up, in points at 100% zoom from the top left corner of the text.
public struct LabelGeometry: Codable, Equatable, Sendable {
    public struct Line: Codable, Equatable, Sendable {
        /// Range in the displayed text.
        public let start, length: Int
        public let x, top, width, height, baseline: Double
    }

    public struct EquationBox: Codable, Equatable, Sendable {
        /// Position in the displayed text.
        public let position: Int
        public let x, top, width, height, baseline: Double
    }

    /// The width lines were broken to.
    public let width: Double
    public let height: Double
    public let lines: [Line]
    public let equations: [EquationBox]

    /// Equations that stick out of the shape. They are still drawn in full.
    public var overflowingEquations: [EquationBox] {
        equations.filter { $0.x < -0.01 || $0.x + $0.width > width + 0.01 }
    }
}

/// A laid out paragraph that also draws its equations. Every label, on every surface, is drawn by this class.
final class LabelFragment: NSTextLayoutFragment {
    struct PlacedEquation {
        let attachment: EquationAttachment
        /// Position in the paragraph.
        let offset: Int
        /// The equation itself, relative to the fragment.
        let frame: CGRect
        let baseline: CGFloat
    }

    func equations() -> [PlacedEquation] {
        guard let storage = (textElement as? NSTextParagraph)?.attributedString, let start = textElement?.elementRange?.location else { return [] }
        var placed: [PlacedEquation] = []
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard let attachment = value as? EquationAttachment,
                  let location = textLayoutManager?.location(start, offsetBy: range.location),
                  let line = textLineFragments.first(where: { NSLocationInRange(range.location, $0.characterRange) })
            else { return }
            let baseline = line.typographicBounds.minY + line.glyphOrigin.y
            let math = attachment.math
            let size = attachment.fontSize
            let frame = CGRect(
                x: frameForTextAttachment(at: location).minX, y: baseline - math.height * size,
                width: math.width * size, height: (math.height + math.depth) * size,
            )
            placed.append(PlacedEquation(attachment: attachment, offset: range.location, frame: frame, baseline: baseline))
        }
        return placed
    }

    /// An equation wider than its shape stays visible, so the drawing area covers it.
    override var renderingSurfaceBounds: CGRect {
        equations().reduce(super.renderingSurfaceBounds) { $0.union($1.frame.insetBy(dx: -2, dy: -2)) }
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        super.draw(at: point, in: context)
        for equation in equations() {
            let origin = CGPoint(x: point.x + equation.frame.minX, y: point.y + equation.baseline)
            equation.attachment.math.draw(in: context, at: origin, fontSize: equation.attachment.fontSize)
        }
    }
}
