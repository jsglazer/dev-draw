/// A query for one column of a table:
///
///     column [WHERE conditions joined by AND/OR] [UNIQUE] [SORT column [ASC|DESC]]
///
/// AND binds before OR. Column names with spaces or keywords are quoted. This is ModDrawIO's language, with the same results.
public struct TableQuery: Equatable, Sendable {
    enum Operator: String, CaseIterable { case equal = "=", notEqual = "!=", less = "<", lessOrEqual = "<=", greater = ">", greaterOrEqual = ">=" }

    struct Condition: Equatable {
        let column: String
        let comparison: Operator
        let value: String
    }

    let column: String
    /// Groups joined by OR. Each holds conditions joined by AND.
    var any: [[Condition]] = []
    var isUnique = false
    var sort: (column: String, descending: Bool)?

    public static func == (one: Self, other: Self) -> Bool {
        one.column == other.column && one.any == other.any && one.isUnique == other.isUnique
            && one.sort?.column == other.sort?.column && one.sort?.descending == other.sort?.descending
    }

    public init(_ text: String) throws(DataError) {
        var parser = try QueryParser(text)
        column = try parser.column("at the start")
        if parser.accept("WHERE") {
            repeat {
                var group: [Condition] = []
                repeat { try group.append(parser.condition()) } while parser.accept("AND")
                any.append(group)
            } while parser.accept("OR")
        }
        isUnique = parser.accept("UNIQUE")
        if parser.accept("SORT") {
            let name = try parser.column("after SORT")
            sort = (name, parser.accept("ASC") ? false : parser.accept("DESC"))
        }
        try parser.expectEnd()
    }

    /// The matching cells in order, or none. Fails for a column that does not exist.
    public func run(on table: DataTable) throws(DataError) -> [String] {
        let column = try Self.index(of: column, in: table)
        var groups: [[(index: Int, condition: Condition)]] = []
        for group in any {
            var found: [(Int, Condition)] = []
            for condition in group { try found.append((Self.index(of: condition.column, in: table), condition)) }
            groups.append(found)
        }
        var rows = table.rows.filter { row in
            groups.isEmpty || groups.contains { $0.allSatisfy { Self.matches(row[$0.index], $0.condition.comparison, $0.condition.value) } }
        }
        if let sort {
            let key = try Self.index(of: sort.column, in: table)
            // Equal rows keep the order of the file.
            rows = rows.enumerated().sorted { one, other in
                let order = Self.sortOrder(one.element[key], other.element[key], descending: sort.descending)
                return order == 0 ? one.offset < other.offset : order < 0
            }.map(\.element)
        }
        let cells = rows.map { $0[column] }
        guard isUnique else { return cells }
        var seen: Set<[UInt16]> = []
        return cells.filter { seen.insert(Array($0.utf16)).inserted }
    }

    private static func index(of name: String, in table: DataTable) throws(DataError) -> Int {
        guard let index = table.columns.firstIndex(of: name) else {
            throw DataError("There is no column \"\(name)\". The columns are: \(table.columns.joined(separator: ", "))")
        }
        guard table.columns.lastIndex(of: name) == index else { throw DataError("More than one column is called \"\(name)\".") }
        return index
    }

    // MARK: Comparing

    /// The value of a text that is a number as a whole, such as ` 12 `, `.5` or `1e-5`.
    static func number(_ text: String) -> Double? {
        var rest = text.utf8.drop { isSpace($0) }
        while let last = rest.last, isSpace(last) { rest.removeLast() }
        let number = String(decoding: rest, as: UTF8.self)
        if let sign = rest.first, sign == UInt8(ascii: "+") || sign == UInt8(ascii: "-") { rest = rest.dropFirst() }
        func digits() -> Int {
            let count = rest.prefix { (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains($0) }.count
            rest = rest.dropFirst(count)
            return count
        }
        var count = digits()
        if rest.first == UInt8(ascii: ".") { rest = rest.dropFirst(); count += digits() }
        guard count > 0 else { return nil }
        if rest.first == UInt8(ascii: "e") || rest.first == UInt8(ascii: "E") {
            rest = rest.dropFirst()
            if rest.first == UInt8(ascii: "+") || rest.first == UInt8(ascii: "-") { rest = rest.dropFirst() }
            guard digits() > 0 else { return nil }
        }
        return rest.isEmpty ? Double(number) : nil
    }

    private static func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || (0x09 ... 0x0D).contains(byte) }

    private static func isMissing(_ text: String) -> Bool { text == "NA" || text.allSatisfy(\.isWhitespace) }

    /// Numbers if both are numbers, otherwise text by code unit, so the result does not depend on the language of the system.
    private static func order(_ one: String, _ other: String) -> Int {
        if let one = number(one), let other = number(other) { return one < other ? -1 : one > other ? 1 : 0 }
        if one.utf16.elementsEqual(other.utf16) { return 0 }
        return one.utf16.lexicographicallyPrecedes(other.utf16) ? -1 : 1
    }

    /// `NA` and blank cells match nothing but an explicit `= "NA"` or `= ""`.
    static func matches(_ cell: String, _ comparison: Operator, _ value: String) -> Bool {
        if isMissing(cell) { return comparison == .equal && trimmed(cell) == trimmed(value) }
        if isMissing(value) { return comparison == .notEqual }
        let order = order(cell, value)
        return switch comparison {
        case .equal: order == 0
        case .notEqual: order != 0
        case .less: order < 0
        case .lessOrEqual: order <= 0
        case .greater: order > 0
        case .greaterOrEqual: order >= 0
        }
    }

    private static func trimmed(_ text: String) -> Substring {
        var rest = text.drop(while: \.isWhitespace)
        while rest.last?.isWhitespace == true { rest.removeLast() }
        return rest
    }

    /// Numbers come before text, so that a column with both has one order. `NA` and blanks are last in both directions.
    private static func sortOrder(_ one: String, _ other: String, descending: Bool) -> Int {
        let missing = (isMissing(one), isMissing(other))
        if missing.0 || missing.1 { return missing.0 == missing.1 ? 0 : missing.0 ? 1 : -1 }
        let numbers = (number(one) != nil, number(other) != nil)
        let order = numbers.0 == numbers.1 ? order(one, other) : numbers.0 ? -1 : 1
        return descending ? -order : order
    }
}

/// Takes the words of a query apart.
private struct QueryParser {
    private enum Token: Equatable {
        case quoted(String), comparison(TableQuery.Operator), word(String), keyword(String)

        var text: String {
            switch self {
            case let .quoted(text), let .word(text), let .keyword(text): text
            case let .comparison(comparison): comparison.rawValue
            }
        }
    }

    private static let keywords: Set<String> = ["WHERE", "AND", "OR", "UNIQUE", "SORT", "ASC", "DESC"]
    private static let quotes: Set<Character> = ["\"", "'", "`"]
    private static let signs: Set<Character> = ["=", "!", "<", ">"]

    private var tokens: [Token] = []
    private var position = 0

    init(_ text: String) throws(DataError) {
        var rest = Substring(text).drop(while: \.isWhitespace)
        while let first = rest.first {
            if Self.quotes.contains(first) {
                try tokens.append(.quoted(Self.quoted(&rest, first)))
            } else if Self.signs.contains(first) {
                let sign = TableQuery.Operator(rawValue: String(rest.prefix(2))) ?? TableQuery.Operator(rawValue: String(first))
                guard let sign else { throw Self.unreadable(rest) }
                tokens.append(.comparison(sign))
                rest = rest.dropFirst(sign.rawValue.count)
            } else {
                let word = rest.prefix { !$0.isWhitespace && !Self.quotes.contains($0) && !Self.signs.contains($0) }
                let upper = word.uppercased()
                tokens.append(Self.keywords.contains(upper) ? .keyword(upper) : .word(String(word)))
                rest = rest.dropFirst(word.count)
            }
            rest = rest.drop(while: \.isWhitespace)
        }
    }

    private static func unreadable(_ text: Substring) -> DataError { DataError("Cannot read the query from here: \(text)") }

    /// Two quotes inside a quoted text stand for one.
    private static func quoted(_ rest: inout Substring, _ quote: Character) throws(DataError) -> String {
        let start = rest
        rest = rest.dropFirst()
        var out = ""
        while let next = rest.first {
            rest = rest.dropFirst()
            if next != quote { out.append(next); continue }
            guard rest.first == quote else { return out }
            out.append(quote)
            rest = rest.dropFirst()
        }
        throw unreadable(start)
    }

    private var next: Token? { position < tokens.count ? tokens[position] : nil }
    private var found: String { next.map { "found \"\($0.text)\"" } ?? "the query ends" }

    mutating func accept(_ keyword: String) -> Bool {
        guard next == .keyword(keyword) else { return false }
        position += 1
        return true
    }

    mutating func column(_ place: String) throws(DataError) -> String {
        switch next {
        case let .word(name), let .quoted(name):
            position += 1
            return name
        default: throw DataError("Expected a column name \(place), but \(found).")
        }
    }

    mutating func condition() throws(DataError) -> TableQuery.Condition {
        let column = try column("in the condition")
        guard case let .comparison(comparison) = next else {
            let signs = TableQuery.Operator.allCases.map(\.rawValue).joined(separator: " ")
            throw DataError("Expected one of \(signs) after \"\(column)\", but \(found).")
        }
        position += 1
        switch next {
        case let .quoted(value):
            position += 1
            return .init(column: column, comparison: comparison, value: value)
        case let .word(value) where TableQuery.number(value) != nil:
            position += 1
            return .init(column: column, comparison: comparison, value: value)
        default:
            throw DataError("Expected a number or text in quotes after \"\(column) \(comparison.rawValue)\", but \(found).")
        }
    }

    func expectEnd() throws(DataError) {
        if next != nil { throw DataError("The query should end here, but \(found).") }
    }
}
