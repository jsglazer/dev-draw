import CoreGraphics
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
}
