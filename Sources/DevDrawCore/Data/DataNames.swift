/// The rules for the names in `%alias.name%`. They are those of ModDrawIO, so the same names work in both apps.
public enum DataNames {
    private static let reservedPrefixes = ["width", "height", "length", "pagecount", "pagenumber"]
    private static let reserved: Set<String> = [
        "id", "date", "time", "timestamp", "page", "filename", "label", "tooltip", "placeholder", "placeholders", "devdraw",
    ]

    /// Why an alias cannot be used, or nil if it can.
    public static func problem(withAlias alias: String) -> String? {
        guard let first = alias.unicodeScalars.first, first == "_" || isLetter(first), alias.unicodeScalars.allSatisfy(isNamePart) else {
            return "Use letters, digits, _ and - only, starting with a letter."
        }
        if let prefix = reservedPrefixes.first(where: alias.hasPrefix) { return "Names that start with \"\(prefix)\" are reserved." }
        return reserved.contains(alias) ? "\"\(alias)\" is reserved." : nil
    }

    /// Why the name of a value or query cannot be used, or nil if it can.
    public static func problem(withName name: String) -> String? {
        isSegment(name[...]) ? nil : "Use letters, digits, _ and - only."
    }

    /// Whether a text is `alias.name`, with any number of further parts.
    public static func isKey(_ key: String) -> Bool {
        let parts = key.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count > 1 && parts.allSatisfy(isSegment) && problem(withAlias: String(parts[0])) == nil
    }

    static func isPath(_ path: String) -> Bool { path.split(separator: ".", omittingEmptySubsequences: false).allSatisfy(isSegment) }

    public static func alias(of key: String) -> String { String(key.prefix { $0 != "." }) }

    /// Suggests an alias for a file.
    public static func suggestedAlias(for fileName: String, taken: [String]) -> String {
        var name = fileName.split(separator: "/").last.map(String.init) ?? ""
        if let dot = name.lastIndex(of: ".") { name = String(name[..<dot]) }
        var base = ""
        for scalar in name.unicodeScalars {
            if isNamePart(scalar) { base.unicodeScalars.append(scalar) } else if !base.hasSuffix("_") { base += "_" }
        }
        base = String(String.UnicodeScalarView(base.unicodeScalars.drop { $0 != "_" && !isLetter($0) }))
        if problem(withAlias: base) != nil { base = "data_" + base }
        var result = base
        var number = 2
        while taken.contains(result) { result = base + String(number); number += 1 }
        return result
    }

    private static func isSegment(_ text: Substring) -> Bool { !text.isEmpty && text.unicodeScalars.allSatisfy(isNamePart) }

    static func isNamePart(_ scalar: Unicode.Scalar) -> Bool {
        if scalar == "_" || scalar == "-" || isLetter(scalar) { return true }
        return switch scalar.properties.generalCategory {
        case .decimalNumber, .letterNumber, .otherNumber: true
        default: false
        }
    }

    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: true
        default: false
        }
    }
}
