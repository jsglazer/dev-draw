import CoreGraphics
import CoreText
import Foundation
import SwaTex
import SwaTexRender

/// Why an equation cannot be drawn.
public struct MathError: Error, Equatable, Sendable {
    public let message: String
}

/// An equation's text colour, in sRGB.
public struct MathColor: Hashable, Sendable {
    public let red, green, blue, alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

/// A typeset equation. Sizes are in ems: multiply by the font size.
public struct MathLayout: Sendable {
    public let width: Double
    /// Above the baseline.
    public let height: Double
    /// Below the baseline.
    public let depth: Double
    fileprivate let list: DisplayList

    /// Draws the equation as vector outlines into a context whose y axis points down.
    /// - Parameter origin: the left end of the baseline.
    public func draw(in context: CGContext, at origin: CGPoint, fontSize: CGFloat) {
        let options = RenderOptions(fontSize: fontSize, padding: 0)
        context.saveGState()
        // The renderer expects y up, with the bottom of the equation at zero.
        context.translateBy(x: origin.x, y: origin.y + depth * fontSize)
        context.scaleBy(x: 1, y: -1)
        // It clamps boxes smaller than a point, so shift by what it clamped to keep the baseline exact.
        context.translateBy(x: 0, y: (height + depth) * fontSize - DisplayListRenderer.metrics(for: list, options: options).height)
        DisplayListRenderer.draw(list, in: context, options: options)
        context.restoreGState()
    }
}

/// One piece of an equation or text as an outline, for exports that must not depend on fonts.
public enum OutlinePart {
    case fill(CGPath, CGColor)
    case stroke(CGPath, CGColor, width: CGFloat, dash: [CGFloat])
    /// A character that exists only as a picture, such as an emoji.
    case picture(CTFont, CGGlyph, at: CGPoint)
}

public extension MathLayout {
    /// The outlines of everything that `draw` draws, in the same place.
    func parts(at origin: CGPoint, fontSize em: CGFloat) -> [OutlinePart] {
        let top = origin.y - height * em
        func place(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: origin.x + x * em, y: top + y * em) }
        return list.items.flatMap { item -> [OutlinePart] in
            switch item {
            case let .glyphPath(x, y, scale, font, charCode, color):
                return [Self.glyph(charCode, font: font, size: scale * em, at: place(x, y), color: color.cgColor)]
            case let .line(x, y, width, thickness, color, dashed):
                let start = place(x, y), thickness = max(thickness * em, 0.5)
                guard dashed else {
                    let bar = CGRect(x: start.x, y: start.y - thickness / 2, width: width * em, height: thickness)
                    return [.fill(CGPath(rect: bar, transform: nil), color.cgColor)]
                }
                let path = CGMutablePath()
                path.addLines(between: [start, CGPoint(x: start.x + width * em, y: start.y)])
                return [.stroke(path, color.cgColor, width: thickness, dash: [3 * thickness, 3 * thickness])]
            case let .rect(x, y, width, height, color):
                let size = CGSize(width: max(width * em, 1), height: max(height * em, 1))
                return [.fill(CGPath(rect: CGRect(origin: place(x, y), size: size), transform: nil), color.cgColor)]
            case let .path(x, y, commands, fill, color):
                // Each closed figure is filled by itself, so overlapping ones do not cut holes into each other.
                var figures: [[PathCommand]] = []
                for command in commands {
                    if case .moveTo = command, fill || figures.isEmpty { figures.append([]) }
                    if figures.isEmpty { figures.append([]) }
                    figures[figures.count - 1].append(command)
                }
                return figures.map { figure in
                    let path = Self.path(figure) { place(x + $0, y + $1) }
                    return fill ? .fill(path, color.cgColor) : .stroke(path, color.cgColor, width: 1.5, dash: [])
                }
            }
        }
    }

    private static func path(_ commands: [PathCommand], _ place: (Double, Double) -> CGPoint) -> CGPath {
        let path = CGMutablePath()
        for command in commands {
            switch command {
            case let .moveTo(x, y): path.move(to: place(x, y))
            case let .lineTo(x, y): path.addLine(to: place(x, y))
            case let .cubicTo(x1, y1, x2, y2, x, y): path.addCurve(to: place(x, y), control1: place(x1, y1), control2: place(x2, y2))
            case let .quadTo(x1, y1, x, y): path.addQuadCurve(to: place(x, y), control: place(x1, y1))
            case .close: path.closeSubpath()
            }
        }
        return path
    }

    private static func glyph(_ code: UInt32, font name: String, size: CGFloat, at point: CGPoint, color: CGColor) -> OutlinePart {
        let id = FontId(rawValue: name) ?? .mainRegular
        let text = String(id.ttfGlyphScalar(forDisplayCharCode: code))
        func find(_ font: CTFont) -> CGGlyph? {
            let units = Array(text.utf16)
            var glyphs = [CGGlyph](repeating: 0, count: units.count)
            return CTFontGetGlyphsForCharacters(font, units, &glyphs, units.count) ? glyphs.first : nil
        }
        var font = KaTeXFontProvider.shared.font(for: id, size: size)
        var glyph = find(font)
        if glyph == nil {
            // The same choice of system font that the renderer makes for characters the math fonts lack.
            let base = CTFontCreateUIFontForLanguage(.system, size, nil) ?? font
            font = CTFontCreateForString(base, text as CFString, CFRange(location: 0, length: text.utf16.count))
            glyph = find(font)
        }
        guard let glyph else { return .fill(CGMutablePath(), color) }
        var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: point.x, ty: point.y)
        if let path = CTFontCreatePathForGlyph(font, glyph, &flip) { return .fill(path, color) }
        return CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs) ? .picture(font, glyph, at: point) : .fill(CGMutablePath(), color)
    }
}

/// DevDraw's only way to typeset math. Nothing outside this module knows which engine is behind it.
public enum MathTypesetter {
    /// Longest LaTeX accepted, in UTF-16 units. Escaping can double a source that was within the label limits.
    static let maxLength = 8000
    /// Longest LaTeX accepted when it defines macros. Each use repeats the whole definition, so a long one could freeze the app for seconds.
    static let maxLengthWithMacros = 1000
    private static let macroDefinitions = ["\\def", "\\gdef", "\\edef", "\\xdef", "\\let", "\\futurelet", "command"]
    /// Largest side of an equation, in ems.
    static let maxExtent = 2000.0

    public static func layout(_ latex: String, isDisplay: Bool, color: MathColor) throws(MathError) -> MathLayout {
        let limit = maxLength(of: latex)
        guard latex.utf16.count <= limit else { throw MathError(message: "The equation is longer than \(limit) characters.") }
        let list: DisplayList
        do {
            list = try SwaTexEngine.displayList(for: latex, style: isDisplay ? .display : .text, color: Color(color), cache: .shared)
        } catch {
            throw MathError(message: String(describing: error))
        }
        guard !list.truncated else { throw MathError(message: "The equation is nested too deeply.") }
        guard [list.width, list.height, list.depth].allSatisfy({ $0.isFinite && abs($0) <= maxExtent }) else {
            throw MathError(message: "The equation is too large to draw.")
        }
        return MathLayout(width: max(0, list.width), height: list.height, depth: list.depth, list: list)
    }

    private static func maxLength(of latex: String) -> Int {
        guard latex.utf16.count > maxLengthWithMacros, macroDefinitions.contains(where: latex.contains) else { return maxLength }
        return maxLengthWithMacros
    }

    public static func canTypeset(_ latex: String, isDisplay: Bool) -> Bool {
        (try? layout(latex, isDisplay: isDisplay, color: MathColor(red: 0, green: 0, blue: 0, alpha: 1))) != nil
    }
}

private extension SwaTex.Color {
    init(_ color: MathColor) {
        self.init(r: Float(color.red), g: Float(color.green), b: Float(color.blue), a: Float(color.alpha))
    }

    var cgColor: CGColor { CGColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a)) }
}
