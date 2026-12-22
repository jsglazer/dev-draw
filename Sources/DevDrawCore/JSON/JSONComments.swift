/// JSON with comments (JSONC), as editors use it for their settings.
enum JSONComments {
    /// The same text as plain JSON: `//` and `/* */` comments and a comma before a closing bracket become spaces.
    ///
    /// Line breaks stay, so an error still names the right line. What is inside a string is never touched.
    /// - Throws: if a comment is not closed.
    static func removed(from bytes: [UInt8]) throws(DataError) -> [UInt8] { // swiftlint:disable:this cyclomatic_complexity
        let quote = UInt8(ascii: "\""), backslash = UInt8(ascii: "\\"), slash = UInt8(ascii: "/"), star = UInt8(ascii: "*"), space = UInt8(ascii: " ")
        let lineFeed = UInt8(ascii: "\n"), carriageReturn = UInt8(ascii: "\r")
        var out = bytes, index = 0, line = 1
        // The last comma, as long as only spaces and comments have come after it.
        var comma: Int?
        func isBreak(_ byte: UInt8) -> Bool { byte == lineFeed || byte == carriageReturn }
        while index < out.count {
            let byte = out[index], next = index + 1 < out.count ? out[index + 1] : 0
            if byte == quote {
                comma = nil
                index += 1
                while index < out.count, out[index] != quote {
                    if out[index] == lineFeed { line += 1 }
                    index += out[index] == backslash ? 2 : 1
                }
                index += 1
            } else if byte == slash, next == slash {
                while index < out.count, !isBreak(out[index]) { out[index] = space; index += 1 }
            } else if byte == slash, next == star {
                let start = line
                (out[index], out[index + 1]) = (space, space)
                index += 2
                while index + 1 < out.count, !(out[index] == star && out[index + 1] == slash) {
                    if out[index] == lineFeed { line += 1 }
                    if !isBreak(out[index]) { out[index] = space }
                    index += 1
                }
                guard index + 1 < out.count else { throw DataError("Line \(start): A comment is not closed.") }
                (out[index], out[index + 1]) = (space, space)
                index += 2
            } else {
                if byte == UInt8(ascii: ",") { comma = index } else if byte == UInt8(ascii: "}") || byte == UInt8(ascii: "]") {
                    if let comma { out[comma] = space }
                    comma = nil
                } else if ![space, UInt8(ascii: "\t"), lineFeed, carriageReturn].contains(byte) { comma = nil }
                if byte == lineFeed { line += 1 }
                index += 1
            }
        }
        return out
    }
}
