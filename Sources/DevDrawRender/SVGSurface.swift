import CoreGraphics
import CoreText
import DevDrawCore
import DevDrawMath
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Writes a drawing as SVG. All text becomes outlines, so it looks the same on a computer without the fonts.
@MainActor
final class SVGSurface: DrawingSurface {
    private var body = ""
    /// How many groups have to be closed at the end of each `separately`.
    private var openGroups = [0]
    private var clips = 0

    /// The finished file, showing one part of the page.
    func document(showing area: CGRect, background: RGBA?) -> String {
        let box = [area.minX, area.minY, area.width, area.height].map(Self.number).joined(separator: " ")
        let size = "width=\"\(Self.number(area.width))\" height=\"\(Self.number(area.height))\""
        var out = "<svg xmlns=\"http://www.w3.org/2000/svg\" \(size) viewBox=\"\(box)\">\n"
        if let background { out += "<path d=\"\(Self.data(CGPath(rect: area, transform: nil)))\" \(Self.paint("fill", .make(background)))/>\n" }
        return out + body + "</svg>\n"
    }

    // MARK: DrawingSurface

    func separately(_ content: () -> Void) {
        openGroups.append(0)
        content()
        for _ in 0 ..< openGroups.removeLast() { body += "</g>\n" }
    }

    private func open(_ attribute: String) {
        body += "<g \(attribute)>\n"
        openGroups[openGroups.count - 1] += 1
    }

    func turn(by degrees: Double, about center: CGPoint) {
        open("transform=\"rotate(\(Self.number(degrees)) \(Self.number(center.x)) \(Self.number(center.y)))\"")
    }

    func leaveOut(_ box: CGRect, of area: CGRect) {
        clips += 1
        let path = CGMutablePath()
        path.addRect(area)
        // The hole runs the other way round, which cuts it out under either fill rule: not every program knows `clip-rule`.
        path.addLines(between: [box.origin, CGPoint(x: box.minX, y: box.maxY), CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.maxX, y: box.minY)])
        path.closeSubpath()
        body += "<clipPath id=\"gap-\(clips)\"><path d=\"\(Self.data(path))\"/></clipPath>\n"
        open("clip-path=\"url(#gap-\(clips))\"")
    }

    func fill(_ path: CGPath, _ color: RGBA) { fill(path, .make(color)) }

    private func fill(_ path: CGPath, _ color: CGColor) {
        if !path.isEmpty { body += "<path d=\"\(Self.data(path))\" \(Self.paint("fill", color))/>\n" }
    }

    func stroke(_ path: CGPath, _ color: RGBA, _ stroke: Stroke) {
        self.stroke(path, .make(color), width: stroke.width, dash: stroke.dashLengths, cap: stroke.dash == .dotted ? "round" : "butt")
    }

    private func stroke(_ path: CGPath, _ color: CGColor, width: CGFloat, dash: [CGFloat], cap: String) {
        var style = "fill=\"none\" \(Self.paint("stroke", color)) stroke-width=\"\(Self.number(width))\" stroke-linejoin=\"round\" stroke-linecap=\"\(cap)\""
        if !dash.isEmpty { style += " stroke-dasharray=\"\(dash.map(Self.number).joined(separator: " "))\"" }
        body += "<path d=\"\(Self.data(path))\" \(style)/>\n"
    }

    func draw(_ label: LabelLayout, at origin: CGPoint) {
        for part in label.parts(at: origin) {
            switch part {
            case let .fill(path, color): fill(path, color)
            case let .stroke(path, color, width, dash): stroke(path, color, width: width, dash: dash, cap: "butt")
            case let .picture(font, glyph, point): addPicture(of: glyph, font, at: point)
            }
        }
    }

    func draw(_ image: ShapeImage, in rect: CGRect) {
        let size = [("x", rect.minX), ("y", rect.minY), ("width", rect.width), ("height", rect.height)]
            .map { "\($0)=\"\(Self.number($1))\"" }.joined(separator: " ")
        body += "<image \(size) preserveAspectRatio=\"none\" href=\"\(image.dataURI)\"/>\n"
    }

    /// Emoji have no outlines. Apart from pictures, they are the only thing in an SVG that is not a path.
    private func addPicture(of glyph: CGGlyph, _ font: CTFont, at point: CGPoint) {
        var glyph = glyph
        let box = CTFontGetBoundingRectsForGlyphs(font, .default, &glyph, nil, 1).insetBy(dx: -1, dy: -1)
        let scale: CGFloat = 4
        guard let context = PNGFile.context(width: Int((box.width * scale).rounded(.up)), height: Int((box.height * scale).rounded(.up))) else { return }
        context.scaleBy(x: scale, y: scale)
        var position = CGPoint(x: -box.minX, y: -box.minY)
        CTFontDrawGlyphs(font, &glyph, &position, 1, context)
        guard let image = context.makeImage(), let data = PNGFile.data(image, scale: scale) else { return }
        let place = CGRect(x: point.x + box.minX, y: point.y - box.maxY, width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let size = [("x", place.minX), ("y", place.minY), ("width", place.width), ("height", place.height)]
            .map { "\($0)=\"\(Self.number($1))\"" }.joined(separator: " ")
        body += "<image \(size) href=\"data:image/png;base64,\(data.base64EncodedString())\"/>\n"
    }

    // MARK: Text of the file

    /// At most three decimals, always with a point, whatever the language of the system is.
    nonisolated static func number(_ value: CGFloat) -> String {
        let rounded = (Double(value) * 1000).rounded() / 1000
        // Every number of a drawing is within the limits of the file format, so whole ones fit an integer.
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
    }

    private static func paint(_ attribute: String, _ color: CGColor) -> String {
        let parts = color.components ?? [0, 0, 0, 1]
        let hex = parts.prefix(3).map { component -> String in
            let byte = Int((min(1, max(0, component)) * 255).rounded())
            return (byte < 16 ? "0" : "") + String(byte, radix: 16, uppercase: true)
        }.joined()
        let paint = "\(attribute)=\"#\(hex)\""
        return color.alpha < 1 ? paint + " \(attribute)-opacity=\"\(number(color.alpha))\"" : paint
    }

    nonisolated static func data(_ path: CGPath) -> String {
        var out = ""
        path.applyWithBlock { element in
            let points = element.pointee.points
            func text(_ letter: String, _ count: Int) -> String {
                letter + (0 ..< count).map { number(points[$0].x) + " " + number(points[$0].y) }.joined(separator: " ")
            }
            switch element.pointee.type {
            case .moveToPoint: out += text("M", 1)
            case .addLineToPoint: out += text("L", 1)
            case .addQuadCurveToPoint: out += text("Q", 2)
            case .addCurveToPoint: out += text("C", 3)
            case .closeSubpath: out += "Z"
            @unknown default: break
            }
        }
        return out
    }
}

enum PNGFile {
    /// An empty sRGB picture with transparency. Its y axis points up.
    static func context(width: Int, height: Int) -> CGContext? {
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue,
        )
    }

    /// - Parameter scale: pixels per point. It is stored in the file, so that other apps show the picture at its real size.
    static func data(_ image: CGImage, scale: CGFloat, isJPEG: Bool = false) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, (isJPEG ? UTType.jpeg : .png).identifier as CFString, 1, nil) else { return nil }
        var properties = [kCGImagePropertyDPIWidth: 72 * scale, kCGImagePropertyDPIHeight: 72 * scale]
        if isJPEG { properties[kCGImageDestinationLossyCompressionQuality] = 0.92 }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
