/// The fonts a drawing may use. Their files ship with the app, so a drawing looks the same on every device.
public enum LabelFont: String, CaseIterable, Sendable {
    case inter = "Inter"
    case stixTwoText = "STIX Two Text"
    case jetBrainsMono = "JetBrains Mono"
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
