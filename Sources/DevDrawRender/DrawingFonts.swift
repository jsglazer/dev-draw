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

/// The fonts of labels. Bundled ones are loaded from their files, never by name, so a different copy installed on the device cannot take their place.
/// All others are looked up on the device, and Inter stands in for those it does not have.
enum DrawingFonts {
    private struct Face: Hashable {
        let family: LabelFont
        let isBold: Bool
        let isItalic: Bool

        private static let files: [LabelFont: (stem: String, type: String)] = [
            .inter: ("Inter", "ttf"), .stixTwoText: ("STIXTwoText", "ttf"), .jetBrainsMono: ("JetBrainsMono", "ttf"),
            .latinModernRoman: ("LMRoman", "otf"), .latinModernSans: ("LMSans", "otf"), .latinModernMono: ("LMMono", "otf"),
        ]

        /// The bundled file, or nil for a font of the device.
        var fileName: String? {
            guard let file = Self.files[family] else { return nil }
            let face = switch (isBold, isItalic) {
            case (false, false): "Regular"
            case (true, false): "Bold"
            case (false, true): "Italic"
            case (true, true): "BoldItalic"
            }
            return "\(file.stem)-\(face).\(file.type)"
        }
    }

    /// `CTFontDescriptor` is immutable and documented as thread-safe, but not yet marked `Sendable`.
    private struct LoadedFace: @unchecked Sendable {
        let descriptor: CTFontDescriptor
        var metrics: LineMetrics
    }

    /// The space a font asks for around its baseline, as a fraction of its size.
    struct LineMetrics {
        let ascent, descent: CGFloat
    }

    /// Lines of 12 pt for letters of 10 pt, as in LaTeX. The files themselves ask for as much as their tallest bracket needs.
    private static let latexMetrics = LineMetrics(ascent: 0.906, descent: 0.294)

    /// Nil for a family that the device does not have.
    private static let faces = Mutex<[Face: LoadedFace?]>([:])
    private static let reloads = Mutex(0)

    /// Goes up each time the fonts of the device may have changed.
    static var generation: Int { reloads.withLock { $0 } }

    static func reload() {
        faces.withLock { $0 = $0.filter { $0.value != nil && $0.key.fileName != nil } }
        reloads.withLock { $0 += 1 }
    }

    static func isAvailable(_ family: LabelFont) -> Bool { known(Face(family: family, isBold: false, isItalic: false)) != nil }

    /// A font for laying out text. It reports an ascent and descent of zero: see `FontFile.withoutLineMetrics`.
    static func font(_ family: LabelFont, size: CGFloat, bold: Bool = false, italic: Bool = false) -> PlatformFont {
        CTFontCreateWithFontDescriptor(face(family, bold: bold, italic: italic).descriptor, size, nil) as PlatformFont
    }

    /// The real ascent and descent of a font. Half of the font's own line gap goes to each.
    static func lineMetrics(_ family: LabelFont, bold: Bool) -> LineMetrics {
        face(family, bold: bold, italic: false).metrics
    }

    private static func face(_ family: LabelFont, bold: Bool, italic: Bool) -> LoadedFace {
        if let known = known(Face(family: family, isBold: bold, isItalic: italic)) { return known }
        guard let substitute = known(Face(family: .inter, isBold: bold, isItalic: italic)) else {
            // The files are part of the module, so this is a broken build, not something a user can meet.
            preconditionFailure("Missing or damaged bundled font")
        }
        return substitute
    }

    private static func known(_ face: Face) -> LoadedFace? {
        faces.withLock { cache in
            if let known = cache[face] { return known }
            var loaded = face.fileName.map(bundled) ?? installed(face)
            if [.latinModernRoman, .latinModernSans, .latinModernMono].contains(face.family) { loaded?.metrics = latexMetrics }
            cache[face] = .some(loaded)
            return loaded
        }
    }

    private static func bundled(_ fileName: String) -> LoadedFace? {
        guard let url = Bundle.module.url(forResource: fileName, withExtension: nil, subdirectory: "Fonts"),
              let data = try? Data(contentsOf: url),
              let original = CTFontManagerCreateFontDescriptorFromData(data as CFData) else { return nil }
        return load(data, like: CTFontCreateWithFontDescriptor(original, 1, nil))
    }

    private static func installed(_ face: Face) -> LoadedFace? {
        let name = [kCTFontFamilyNameAttribute: face.family.rawValue] as CFDictionary
        let regular = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(name), 1, nil)
        // Core Text answers with some other font if it has none of this name.
        guard (CTFontCopyFamilyName(regular) as String).caseInsensitiveCompare(face.family.rawValue) == .orderedSame else { return nil }
        // Not every family has every face. A heavier one matters more than a slanted one.
        let bold: CTFontSymbolicTraits = face.isBold ? .traitBold : [], italic: CTFontSymbolicTraits = face.isItalic ? .traitItalic : []
        let found = [bold.union(italic), bold, italic].lazy.compactMap {
            CTFontCreateCopyWithSymbolicTraits(regular, 1, nil, $0, [.traitBold, .traitItalic])
        }.first ?? regular
        return FontFile.data(of: found).flatMap { load($0, like: found) }
    }

    /// - Parameter original: the same font with its line metrics, at a size of 1.
    private static func load(_ data: Data, like original: CTFont) -> LoadedFace? {
        guard let flattened = FontFile.withoutLineMetrics(data),
              var descriptor = CTFontManagerCreateFontDescriptorFromData(flattened as CFData) else { return nil }
        if let variation = CTFontCopyVariation(original) {
            descriptor = CTFontDescriptorCreateCopyWithAttributes(descriptor, [kCTFontVariationAttribute: variation] as CFDictionary)
        }
        let halfGap = CTFontGetLeading(original) / 2
        return LoadedFace(
            descriptor: descriptor, metrics: LineMetrics(ascent: CTFontGetAscent(original) + halfGap, descent: CTFontGetDescent(original) + halfGap),
        )
    }
}

/// Edits a TrueType or OpenType font in memory. The files themselves are never changed.
enum FontFile {
    /// The tables of a font as a file of its own. A font of the system can be one of many in its file, which the app may not even be allowed to read.
    static func data(of font: CTFont) -> Data? {
        guard let tags = CTFontCopyAvailableTables(font, []) else { return nil }
        // The list holds plain numbers instead of objects.
        let tables = (0 ..< CFArrayGetCount(tags)).compactMap { index -> (tag: UInt32, data: Data)? in
            let tag = UInt32(truncatingIfNeeded: UInt(bitPattern: CFArrayGetValueAtIndex(tags, index)))
            return CTFontCopyTable(font, tag, []).map { (tag, $0 as Data) }
        }.sorted { $0.tag < $1.tag }
        guard !tables.isEmpty else { return nil }
        func bytes(_ value: Int, _ count: Int) -> Data { Data((0 ..< count).reversed().map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }) }
        let isCFF = tables.contains { $0.tag == 0x4346_4620 || $0.tag == 0x4346_4632 } // "CFF " and "CFF2"
        let power = Int(Double(tables.count).exponent)
        var head = bytes(isCFF ? 0x4F54_544F : 0x0001_0000, 4) + bytes(tables.count, 2)
        head += bytes(16 << power, 2) + bytes(power, 2) + bytes(16 * tables.count - 16 << power, 2)
        var body = Data()
        let start = 12 + 16 * tables.count
        for table in tables {
            // Nobody checks the checksums.
            head += bytes(Int(table.tag), 4) + bytes(0, 4) + bytes(start + body.count, 4) + bytes(table.data.count, 4)
            body += table.data
            body += Data(count: (4 - table.data.count % 4) % 4)
        }
        return head + body
    }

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
        var isCleared = false
        for index in 0 ..< tableCount {
            let record = 12 + 16 * index
            guard let table = integer(record + 8, 4), let length = integer(record + 12, 4) else { return nil }
            let tag = String(decoding: bytes[record ..< record + 4], as: UTF8.self)
            if tag == "CFF ", table + length <= bytes.count {
                bytes.replaceSubrange(table ..< table + length, with: CFFTable.withoutBounds(Array(bytes[table ..< table + length])))
            }
            guard let range = fields[tag] else { continue }
            guard range.upperBound <= length, table + length <= bytes.count else { return nil }
            for offset in range { bytes[table + offset] = 0 }
            // Every font has this table. The other one is missing from some older fonts.
            if tag == "hhea" { isCleared = true }
        }
        return isCleared ? Data(bytes) : nil
    }
}
