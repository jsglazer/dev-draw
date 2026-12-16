import CoreText
import DevDrawCore
import Foundation
import Synchronization

#if canImport(AppKit)
    import AppKit

    public typealias PlatformFont = NSFont
    public typealias PlatformColor = NSColor
#else
    import UIKit

    public typealias PlatformFont = UIFont
    public typealias PlatformColor = UIColor
#endif

/// The bundled fonts. They are loaded from their files, never by name, so a different copy installed on the device cannot take their place.
enum DrawingFonts {
    private struct Face: Hashable {
        let family: LabelFont
        let isBold: Bool
        let isItalic: Bool

        var fileName: String {
            let stem = switch family {
            case .inter: "Inter"
            case .stixTwoText: "STIXTwoText"
            case .jetBrainsMono: "JetBrainsMono"
            }
            let face = switch (isBold, isItalic) {
            case (false, false): "Regular"
            case (true, false): "Bold"
            case (false, true): "Italic"
            case (true, true): "BoldItalic"
            }
            return "\(stem)-\(face)"
        }
    }

    /// `CTFontDescriptor` is immutable and documented as thread-safe, but not yet marked `Sendable`.
    private struct LoadedFace: @unchecked Sendable {
        let descriptor: CTFontDescriptor
        let metrics: LineMetrics
    }

    /// The space a font asks for around its baseline, as a fraction of its size.
    struct LineMetrics {
        let ascent, descent: CGFloat
    }

    private static let faces = Mutex<[Face: LoadedFace]>([:])

    /// A font for laying out text. It reports an ascent and descent of zero: see `FontFile.withoutLineMetrics`.
    static func font(_ family: LabelFont, size: CGFloat, bold: Bool = false, italic: Bool = false) -> PlatformFont {
        CTFontCreateWithFontDescriptor(face(family, bold: bold, italic: italic).descriptor, size, nil) as PlatformFont
    }

    /// The real ascent and descent of a font. Half of the font's own line gap goes to each.
    static func lineMetrics(_ family: LabelFont, bold: Bool) -> LineMetrics {
        face(family, bold: bold, italic: false).metrics
    }

    private static func face(_ family: LabelFont, bold: Bool, italic: Bool) -> LoadedFace {
        let face = Face(family: family, isBold: bold, isItalic: italic)
        return faces.withLock { cache in
            if let known = cache[face] { return known }
            let loaded = load(face)
            cache[face] = loaded
            return loaded
        }
    }

    private static func load(_ face: Face) -> LoadedFace {
        guard let url = Bundle.module.url(forResource: face.fileName, withExtension: "ttf", subdirectory: "Fonts"),
              let data = try? Data(contentsOf: url),
              let original = CTFontManagerCreateFontDescriptorFromData(data as CFData),
              let flattened = FontFile.withoutLineMetrics(data),
              let descriptor = CTFontManagerCreateFontDescriptorFromData(flattened as CFData)
        else {
            // The files are part of the module, so this is a broken build, not something a user can meet.
            preconditionFailure("Missing or damaged bundled font \(face.fileName)")
        }
        let unit = CTFontCreateWithFontDescriptor(original, 1, nil)
        let halfGap = CTFontGetLeading(unit) / 2
        return LoadedFace(descriptor: descriptor, metrics: LineMetrics(ascent: CTFontGetAscent(unit) + halfGap, descent: CTFontGetDescent(unit) + halfGap))
    }
}

/// Edits a TrueType font in memory. The files in the bundle are never changed.
enum FontFile {
    /// Returns the font with its ascent, descent and line gap set to zero.
    ///
    /// TextKit 2 rounds each font's ascent and descent to whole points on macOS but not on iOS, which moves lines by up to half a point per line
    /// between the two. Zero is the one value both agree on. The label sets its line height through the paragraph style instead, which neither
    /// platform rounds (`LabelTextBuilder.paragraphStyle`).
    static func withoutLineMetrics(_ font: Data) -> Data? {
        var bytes = [UInt8](font)
        // hhea: ascender, descender, lineGap. OS/2: the typographic and Windows versions of the same.
        let fields = ["hhea": 4 ..< 10, "OS/2": 68 ..< 78]
        func integer(_ offset: Int, _ length: Int) -> Int? {
            guard offset + length <= bytes.count else { return nil }
            return bytes[offset ..< offset + length].reduce(0) { $0 << 8 | Int($1) }
        }
        guard let tableCount = integer(4, 2) else { return nil }
        var cleared = 0
        for index in 0 ..< tableCount {
            let record = 12 + 16 * index
            guard let table = integer(record + 8, 4), let length = integer(record + 12, 4) else { return nil }
            guard let range = fields[String(decoding: bytes[record ..< record + 4], as: UTF8.self)] else { continue }
            guard range.upperBound <= length, table + length <= bytes.count else { return nil }
            for offset in range { bytes[table + offset] = 0 }
            cleared += 1
        }
        return cleared == fields.count ? Data(bytes) : nil
    }
}
