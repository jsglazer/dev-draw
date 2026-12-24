import CoreGraphics
import DevDrawCore
import Foundation
import ImageIO

/// What a drawing is drawn on. `DrawingRenderer` decides what goes where; a surface only puts it there.
///
/// There are two: a Core Graphics context, for the screen, PNG and PDF, and SVG text.
@MainActor
protocol DrawingSurface {
    /// Undoes `turn` and `leaveOut` at the end of `body`.
    func separately(_ body: () -> Void)
    /// Turns everything that follows, clockwise.
    func turn(by degrees: Double, about center: CGPoint)
    /// Keeps a rectangle free of everything that follows. `area` must cover all of that.
    func leaveOut(_ box: CGRect, of area: CGRect)
    func fill(_ path: CGPath, _ color: RGBA)
    func stroke(_ path: CGPath, _ color: RGBA, _ stroke: Stroke)
    func draw(_ label: LabelLayout, at origin: CGPoint)
    /// Stretches a picture over a rectangle.
    func draw(_ image: ShapeImage, in rect: CGRect)
}

extension Stroke {
    /// The lengths of dashes and gaps. Dots are dashes without length and with round ends.
    var dashLengths: [CGFloat] {
        switch dash {
        case .solid: []
        case .dashed: [4 * width, 3 * width]
        case .dotted: [0, 2.5 * width]
        }
    }
}

extension CGColor {
    static func make(_ color: RGBA) -> CGColor { CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha) }
}

/// Draws into a context whose y axis points down.
struct ContextSurface: DrawingSurface {
    let context: CGContext

    func separately(_ body: () -> Void) {
        context.saveGState()
        body()
        context.restoreGState()
    }

    func turn(by degrees: Double, about center: CGPoint) {
        context.translateBy(x: center.x, y: center.y)
        context.rotate(by: degrees * .pi / 180)
        context.translateBy(x: -center.x, y: -center.y)
    }

    func leaveOut(_ box: CGRect, of area: CGRect) {
        context.addRect(area)
        context.addRect(box)
        context.clip(using: .evenOdd)
    }

    func fill(_ path: CGPath, _ color: RGBA) {
        context.addPath(path)
        context.setFillColor(.make(color))
        context.fillPath()
    }

    func stroke(_ path: CGPath, _ color: RGBA, _ stroke: Stroke) {
        context.addPath(path)
        context.setStrokeColor(.make(color))
        context.setLineWidth(stroke.width)
        context.setLineJoin(.round)
        context.setLineCap(stroke.dash == .dotted ? .round : .butt)
        context.setLineDash(phase: 0, lengths: stroke.dashLengths)
        context.strokePath()
    }

    func draw(_ label: LabelLayout, at origin: CGPoint) { label.draw(in: context, at: origin) }

    func draw(_ image: ShapeImage, in rect: CGRect) {
        guard let picture = PictureCache.shared.picture(of: image) else { return }
        context.saveGState()
        // Core Graphics draws pictures with the y axis up.
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(picture, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }
}

/// Decoded pictures, so that each is decoded once and not every time the screen is drawn.
@MainActor
final class PictureCache {
    static let shared = PictureCache()
    /// How much memory the decoded pictures may take together, in bytes. One picture alone may take more.
    private let limit: Int
    private(set) var size = 0
    private var pictures: [ShapeImage: CGImage] = [:]

    init(limit: Int = 256 * 1024 * 1024) { self.limit = limit }

    func picture(of image: ShapeImage) -> CGImage? {
        if let known = pictures[image] { return known }
        guard let source = CGImageSourceCreateWithData(image.bytes as CFData, nil),
              let picture = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return nil }
        // Pictures of drawings that are closed are not tracked, so the cache starts again when it gets big.
        let bytes = picture.bytesPerRow * picture.height
        if size + bytes > limit { (pictures, size) = ([:], 0) }
        pictures[image] = picture
        size += bytes
        return picture
    }
}

/// Turns the bytes of a picture from the clipboard or a file into one that a drawing can hold.
public enum PictureImport {
    /// The longest side of a pasted picture, in points. Larger ones are shown smaller, and keep all their pixels.
    public static let maxSide = 600.0

    /// The first frame of a picture as a PNG.
    @MainActor
    public static func png(of image: ShapeImage) -> Data? { PictureCache.shared.picture(of: image).flatMap { PNGFile.data($0, scale: 1) } }

    /// PNG, JPEG and GIF are kept as they are. Anything else that the system can read, such as TIFF or HEIC, becomes a PNG.
    /// - Returns: the picture and its size in points, from its pixels and resolution.
    public static func picture(from data: Data) -> (image: ShapeImage, width: Double, height: Double)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let picture = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let dpi = (properties[kCGImagePropertyDPIWidth] as? Double).flatMap { $0 > 0 ? $0 : nil } ?? 72
        var width = Double(picture.width) * 72 / dpi, height = Double(picture.height) * 72 / dpi
        let scale = min(1, maxSide / max(width, height))
        (width, height) = ((width * scale).rounded(), (height * scale).rounded())
        guard width >= 1, height >= 1 else { return nil }
        let image: ShapeImage? = if let format = ShapeImage.format(of: data) {
            ShapeImage(format: format, bytes: [UInt8](data))
        } else {
            PNGFile.data(picture, scale: 1).flatMap { ShapeImage(format: .png, bytes: [UInt8]($0)) }
        }
        return image.map { ($0, width, height) }
    }
}
