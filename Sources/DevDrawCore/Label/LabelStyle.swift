import Foundation

/// The name of a font family.
///
/// The files of some ship with the app, so a drawing that uses only those looks the same on every device. Any other font has to be on the device.
public struct LabelFont: RawRepresentable, Hashable, Sendable {
    public let rawValue: String

    public static let maxLength = 100

    /// Nil if the name cannot be that of a font. Whether the device has it is another question.
    public init?(rawValue: String) {
        // The system keeps names with a dot to itself.
        guard !rawValue.isEmpty, rawValue.utf16.count <= Self.maxLength, !rawValue.hasPrefix("."),
              rawValue.trimmingCharacters(in: .whitespacesAndNewlines) == rawValue,
              !rawValue.unicodeScalars.contains(where: { $0.value < 0x20 }) else { return nil }
        self.rawValue = rawValue
    }

    private init(bundled name: String) { rawValue = name }

    public static let inter = LabelFont(bundled: "Inter")
    public static let stixTwoText = LabelFont(bundled: "STIX Two Text")
    public static let jetBrainsMono = LabelFont(bundled: "JetBrains Mono")
    /// The font of LaTeX documents, which also matches the equations.
    public static let latinModernRoman = LabelFont(bundled: "Latin Modern Roman")
    public static let latinModernSans = LabelFont(bundled: "Latin Modern Sans")
    public static let latinModernMono = LabelFont(bundled: "Latin Modern Mono")

    public static let bundled = [inter, stixTwoText, jetBrainsMono, latinModernRoman, latinModernSans, latinModernMono]
}

/// An sRGB colour with components from 0 to 1.
public struct RGBA: Hashable, Sendable {
    public var red, green, blue, alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public static let black = RGBA(red: 0, green: 0, blue: 0)
}

public enum HorizontalAlignment: String, CaseIterable, Sendable { case left, center, right }
public enum VerticalAlignment: String, CaseIterable, Sendable { case top, middle, bottom }

/// How a whole label is drawn.
public struct LabelStyle: Hashable, Sendable {
    public var font: LabelFont
    /// In points at 100% zoom.
    public var size: Double
    public var alignment: HorizontalAlignment
    public var color: RGBA

    public init(font: LabelFont = .inter, size: Double = 14, alignment: HorizontalAlignment = .left, color: RGBA = .black) {
        self.font = font
        self.size = size
        self.alignment = alignment
        self.color = color
    }
}
