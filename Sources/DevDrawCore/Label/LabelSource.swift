/// Fixed limits that keep hostile or runaway labels from hanging the app.
public enum LabelLimits {
    /// Longest label, in UTF-16 units.
    public static let maxLabelLength = 20000
}

public enum LabelError: Error, Equatable, Sendable {
    case tooLong(length: Int, limit: Int)
}

/// The rules for which characters may appear in a label's source text.
public enum LabelSource {
    /// A tab becomes this many spaces: label text never contains a control character except the line break.
    static let tab = "    "

    /// Cleans typed or pasted text. Line breaks become `\n`, tabs become spaces, and other control characters and the attachment character are dropped.
    public static func normalized(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: needsCleaning) else { return text }
        var out = String.UnicodeScalarView()
        var previousWasCarriageReturn = false
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x0A:
                if !previousWasCarriageReturn { out.append("\n") }
            case 0x0D, 0x85, 0x2028, 0x2029:
                out.append("\n")
            case 0x09:
                out.append(contentsOf: tab.unicodeScalars)
            default:
                if !needsCleaning(scalar) { out.append(scalar) }
            }
            previousWasCarriageReturn = scalar.value == 0x0D
        }
        return String(out)
    }

    private static func needsCleaning(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0A: false
        case 0 ..< 0x20, 0x7F ..< 0xA0, 0x2028, 0x2029, 0xFFFC: true
        default: false
        }
    }
}
