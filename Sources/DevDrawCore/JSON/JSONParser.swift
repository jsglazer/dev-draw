/// Text that cannot be read as JSON at all.
struct JSONSyntaxError: Error, Equatable {
    let line: Int
    let message: String
    /// The ID of the object being read when the error was found.
    let objectID: String?
}

/// A string whose content was damaged by a missing backslash. The parser carries on, so that every one of them can be reported at once.
struct StringDamage: Equatable {
    enum Cause: Equatable {
        /// A control character, which is what `\frac` with a single backslash turns into.
        case controlCharacter(UInt32)
        /// A backslash before a character that JSON does not allow there, such as `\s` in `\sigma`.
        case invalidEscape
    }

    let cause: Cause
    /// The LaTeX command the text probably started as, such as `\frac`.
    let likelyCommand: String?
    let line: Int
    /// Which member or element to take at each level to reach the string.
    let path: [Int]
}

struct ParsedJSON {
    let root: JSONValue
    let damage: [StringDamage]
    /// The line on which each object with an ID starts, for error messages.
    let lines: [String: Int]
}

/// A strict JSON parser, except that it reports damaged strings instead of stopping at the first.
struct JSONParser {
    /// Deeper nesting than any drawing needs. It keeps hostile files from overflowing the stack.
    static let maxDepth = 64

    private static let digits = UInt8(ascii: "0") ... UInt8(ascii: "9")
    /// LaTeX commands that start with n. A `\n` is usually a line break, so only these are taken for a missing backslash.
    private static let commandsInN: Set<String> = [
        "nabla", "natural", "ncong", "ne", "nearrow", "neg", "neq", "newcommand", "nexists", "ngeq", "ngtr", "ni", "nleq", "nless", "nmid", "nobreak",
        "nolimits", "nonumber", "not", "notin", "nparallel", "nprec", "nsim", "nsubseteq", "nsucc", "nsupseteq", "nu", "nwarrow",
    ]

    private let bytes: [UInt8]
    private var position = 0
    private var line = 1
    private var path: [Int] = []
    /// The IDs of the objects around the current position, outermost first.
    private var ids: [String?] = []
    private var damage: [StringDamage] = []
    private var lines: [String: Int] = [:]

    private init(_ bytes: [UInt8]) { self.bytes = bytes }

    static func parse(_ bytes: [UInt8]) throws(JSONSyntaxError) -> ParsedJSON {
        guard String(validating: bytes, as: UTF8.self) != nil else {
            throw JSONSyntaxError(line: 1, message: "The file is not UTF-8 text.", objectID: nil)
        }
        var parser = JSONParser(bytes)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { parser.position = 3 } // byte order mark
        parser.skipSpace()
        guard parser.peek != nil else { throw parser.error("The file is empty.") }
        let root = try parser.value(depth: 0)
        parser.skipSpace()
        guard parser.peek == nil else { throw parser.error("There is more text after the last closing bracket.") }
        return ParsedJSON(root: root, damage: parser.damage, lines: parser.lines)
    }

    // MARK: Reading

    private var peek: UInt8? { position < bytes.count ? bytes[position] : nil }

    private func error(_ message: String) -> JSONSyntaxError {
        JSONSyntaxError(line: line, message: message, objectID: ids.last { $0 != nil } ?? nil)
    }

    private mutating func skipSpace() {
        while let byte = peek, [0x20, 0x09, 0x0A, 0x0D].contains(byte) {
            if byte == 0x0A { line += 1 }
            position += 1
        }
    }

    private mutating func value(depth: Int) throws(JSONSyntaxError) -> JSONValue {
        guard depth < Self.maxDepth else { throw error("The file is nested more than \(Self.maxDepth) levels deep.") }
        switch peek {
        case UInt8(ascii: "{"): return try object(depth: depth)
        case UInt8(ascii: "["): return try array(depth: depth)
        case UInt8(ascii: "\""): return try .string(string())
        case UInt8(ascii: "t"): return try keyword("true", .bool(true))
        case UInt8(ascii: "f"): return try keyword("false", .bool(false))
        case UInt8(ascii: "n"): return try keyword("null", .null)
        case let byte? where byte == UInt8(ascii: "-") || Self.digits.contains(byte): return try number()
        case UInt8(ascii: "}"), UInt8(ascii: "]"): throw error("A value is missing here. Remove the comma before the closing bracket.")
        default: throw error(peek == nil ? "The file ends too early. The last part is missing." : "A value was expected here.")
        }
    }

    private mutating func keyword(_ word: String, _ value: JSONValue) throws(JSONSyntaxError) -> JSONValue {
        guard bytes[position...].starts(with: word.utf8) else { throw error("A value was expected here.") }
        position += word.utf8.count
        return value
    }

    private mutating func number() throws(JSONSyntaxError) -> JSONValue {
        let start = position
        func isDigit(_ byte: UInt8?) -> Bool { byte.map(Self.digits.contains) ?? false }
        if peek == UInt8(ascii: "-") { position += 1 }
        let firstDigit = peek
        var integerDigits = 0
        while isDigit(peek) { position += 1; integerDigits += 1 }
        var isValid = integerDigits > 0 && !(firstDigit == UInt8(ascii: "0") && integerDigits > 1)
        if peek == UInt8(ascii: ".") {
            position += 1
            isValid = isValid && isDigit(peek)
            while isDigit(peek) { position += 1 }
        }
        if peek == UInt8(ascii: "e") || peek == UInt8(ascii: "E") {
            position += 1
            if peek == UInt8(ascii: "+") || peek == UInt8(ascii: "-") { position += 1 }
            isValid = isValid && isDigit(peek)
            while isDigit(peek) { position += 1 }
        }
        let text = String(decoding: bytes[start ..< position], as: UTF8.self)
        guard isValid else { throw error("\(text) is not a valid number.") }
        return .number(text)
    }

    private mutating func array(depth: Int) throws(JSONSyntaxError) -> JSONValue {
        position += 1
        var items: [JSONValue] = []
        skipSpace()
        if peek == UInt8(ascii: "]") { position += 1; return .array([]) }
        while true {
            skipSpace()
            path.append(items.count)
            try items.append(value(depth: depth + 1))
            path.removeLast()
            if try endsAfterItem(with: UInt8(ascii: "]")) { return .array(items) }
        }
    }

    private mutating func object(depth: Int) throws(JSONSyntaxError) -> JSONValue {
        let startLine = line
        position += 1
        ids.append(nil)
        var members: [JSONMember] = []
        var keys: Set<String> = []
        skipSpace()
        if peek == UInt8(ascii: "}") {
            position += 1
            ids.removeLast()
            return .object([])
        }
        while true {
            skipSpace()
            path.append(members.count)
            guard peek == UInt8(ascii: "\"")
            else { throw error(peek == nil ? "The file ends too early. The last part is missing." : "A field name in double quotes was expected here.") }
            let key = try string()
            guard keys.insert(key).inserted else { throw error("The field \"\(key)\" appears twice in the same object.") }
            skipSpace()
            guard peek == UInt8(ascii: ":") else { throw error("A colon is missing after \"\(key)\".") }
            position += 1
            skipSpace()
            let value = try value(depth: depth + 1)
            path.removeLast()
            if key == "id", let id = value.string {
                ids[ids.count - 1] = id
                if lines[id] == nil { lines[id] = startLine }
            }
            members.append(JSONMember(key, value))
            if try endsAfterItem(with: UInt8(ascii: "}")) {
                ids.removeLast()
                return .object(members)
            }
        }
    }

    private mutating func endsAfterItem(with end: UInt8) throws(JSONSyntaxError) -> Bool {
        skipSpace()
        switch peek {
        case UInt8(ascii: ","): position += 1; return false
        case end: position += 1; return true
        default: throw error("A comma or closing bracket is missing before this point.")
        }
    }

    // MARK: Strings

    private mutating func string() throws(JSONSyntaxError) -> String {
        position += 1
        var out: [UInt8] = []
        while let byte = peek {
            position += 1
            switch byte {
            case UInt8(ascii: "\""):
                return String(decoding: out, as: UTF8.self)
            case UInt8(ascii: "\\"):
                try out.append(contentsOf: escape())
            case 0 ..< 0x20:
                noteControlCharacter(UInt32(byte), command: nil)
                if byte == 0x0A { line += 1 }
                out.append(byte)
            case 0x7F:
                noteControlCharacter(0x7F, command: nil)
                out.append(byte)
            case 0xC2 where peek.map { $0 < 0xA0 } == true: // U+0080 to U+009F
                noteControlCharacter(UInt32(bytes[position]), command: nil)
                out.append(byte)
            default:
                out.append(byte)
            }
        }
        throw error("A text is missing its closing quote.")
    }

    private mutating func escape() throws(JSONSyntaxError) -> [UInt8] {
        guard let letter = peek else { throw error("The file ends too early. The last part is missing.") }
        let command = command(at: position)
        position += 1
        switch letter {
        case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"): return [letter]
        case UInt8(ascii: "b"): return control(0x08, command)
        case UInt8(ascii: "f"): return control(0x0C, command)
        case UInt8(ascii: "n"): return control(0x0A, command)
        case UInt8(ascii: "r"): return control(0x0D, command)
        case UInt8(ascii: "t"): return control(0x09, command)
        case UInt8(ascii: "u"):
            if let scalar = unicodeEscape() {
                if scalar.properties.generalCategory == .control { noteControlCharacter(scalar.value, command: nil) }
                return Array(String(Character(scalar)).utf8)
            }
            fallthrough
        default:
            damage.append(StringDamage(cause: .invalidEscape, likelyCommand: command, line: line, path: path))
            position -= 1 // The character itself is read as ordinary text.
            return [UInt8(ascii: "\\")]
        }
    }

    private mutating func control(_ byte: UInt8, _ command: String?) -> [UInt8] {
        noteControlCharacter(UInt32(byte), command: command)
        return [byte]
    }

    private mutating func noteControlCharacter(_ scalar: UInt32, command: String?) {
        damage.append(StringDamage(cause: .controlCharacter(scalar), likelyCommand: command, line: line, path: path))
    }

    /// The backslash and the letters after it, starting at the first letter.
    private func command(at start: Int) -> String? {
        let letters = bytes[start...].prefix(40).prefix { ($0 | 0x20) >= UInt8(ascii: "a") && ($0 | 0x20) <= UInt8(ascii: "z") }
        let name = String(decoding: letters, as: UTF8.self)
        guard name.count > 1, !name.hasPrefix("n") || Self.commandsInN.contains(name) else { return nil }
        return "\\" + name
    }

    /// Reads the digits after `\u`, including a second escape for characters outside the basic plane. Reads nothing if they are not valid.
    private mutating func unicodeEscape() -> Unicode.Scalar? {
        func unit(at start: Int) -> UInt32? {
            guard start + 4 <= bytes.count else { return nil }
            let digits = bytes[start ..< start + 4]
            guard digits.allSatisfy({ Character(Unicode.Scalar($0)).isHexDigit }) else { return nil }
            return UInt32(String(decoding: digits, as: UTF8.self), radix: 16)
        }
        guard let high = unit(at: position) else { return nil }
        if let scalar = Unicode.Scalar(high) {
            position += 4
            return scalar
        }
        guard (0xD800 ..< 0xDC00).contains(high), bytes[(position + 4)...].starts(with: "\\u".utf8),
              let low = unit(at: position + 6), (0xDC00 ..< 0xE000).contains(low),
              let scalar = Unicode.Scalar(0x10000 + (high - 0xD800) << 10 + (low - 0xDC00))
        else { return nil }
        position += 10
        return scalar
    }
}
