/// Why a data file or a query cannot be used. The message is for the user.
public struct DataError: Error, Equatable, Sendable {
    public let message: String
    init(_ message: String) { self.message = message }
}

/// A table of text. No value is ever converted, so `0.50` stays `0.50`.
public struct DataTable: Equatable, Sendable {
    public var columns: [String]
    public var rows: [[String]]

    public init(columns: [String], rows: [[String]]) {
        self.columns = columns
        self.rows = rows
    }
}

/// Reads CSV text. Anything that is not well formed is an error that names the line, because a shifted column would put wrong numbers into a drawing.
struct CSVReader {
    private struct Record {
        let line: Int
        var fields: [String]
    }

    private static let comma = UInt8(ascii: ","), quote = UInt8(ascii: "\""), lineFeed = UInt8(ascii: "\n"), carriageReturn = UInt8(ascii: "\r")

    private let bytes: [UInt8]
    private var position = 0
    private var line = 1

    static func table(_ text: String) throws(DataError) -> DataTable {
        var reader = CSVReader(bytes: Array(text.utf8))
        if reader.bytes.starts(with: [0xEF, 0xBB, 0xBF]) { reader.position = 3 } // byte order mark
        var records: [Record] = []
        while reader.position < reader.bytes.count { if let record = try reader.record() { records.append(record) } }
        guard let header = records.first else { throw DataError("The CSV file is empty.") }
        for record in records where record.fields.count != header.fields.count {
            throw DataError("Line \(record.line) has \(record.fields.count) fields, the header has \(header.fields.count).")
        }
        return DataTable(columns: header.fields, rows: records.dropFirst().map(\.fields))
    }

    private func byte(_ offset: Int = 0) -> UInt8? { position + offset < bytes.count ? bytes[position + offset] : nil }

    private static func endsField(_ byte: UInt8?) -> Bool { byte == nil || byte == comma || byte == lineFeed || byte == carriageReturn }

    /// Nil for a blank line.
    private mutating func record() throws(DataError) -> Record? {
        let start = position
        var record = Record(line: line, fields: [])
        while true {
            try record.fields.append(byte() == Self.quote ? quotedField(recordLine: record.line) : plainField())
            guard byte() == Self.comma else { break }
            position += 1
        }
        let isBlank = position == start
        if byte() == Self.carriageReturn { position += 1; if byte() == Self.lineFeed { position += 1 } } else if byte() == Self.lineFeed { position += 1 }
        line += 1
        return isBlank ? nil : record
    }

    private mutating func plainField() -> String {
        let start = position
        while !Self.endsField(byte()) { position += 1 }
        return String(decoding: bytes[start ..< position], as: UTF8.self)
    }

    private mutating func quotedField(recordLine: Int) throws(DataError) -> String {
        position += 1
        var out: [UInt8] = []
        while byte() != Self.quote || byte(1) == Self.quote {
            guard let next = byte() else { throw DataError("A quoted field that starts in the record at line \(recordLine) has no closing quote.") }
            if next == Self.quote { position += 1 } else if next == Self.lineFeed { line += 1 }
            out.append(next)
            position += 1
        }
        position += 1
        guard Self.endsField(byte()) else { throw DataError("Line \(line) has text after a closing quote.") }
        return String(decoding: out, as: UTF8.self)
    }
}
