/// The row of a data file that fills the placeholders of a picture.
///
/// It is stored as ordinary queries, one for each placeholder, such as `ip WHERE name = "nas01"`. So Reload Data, warnings and undo work as for any
/// other value.
public struct ImageRow: Equatable, Sendable {
    public var alias: String
    /// Empty for the table that is the file itself.
    public var table: String
    /// The column that tells rows apart, and what it holds in this row.
    public var keyColumn: String
    public var key: String
    /// The column for each placeholder.
    public var columns: [String: String]

    public init(alias: String, table: String, keyColumn: String, key: String, columns: [String: String]) {
        self.alias = alias
        self.table = table
        self.keyColumn = keyColumn
        self.key = key
        self.columns = columns
    }

    /// The columns that can tell the rows of a table apart: what they hold is different in each row.
    public static func keyColumns(of table: DataTable) -> [String] {
        table.columns.indices.filter { index in
            let cells = table.rows.map { $0[index] }.filter(isKey)
            // As a query compares them, `1` and `1.0` are the same.
            let different = Set(cells.map { TableQuery.number($0).map { "\($0)" } ?? "text " + $0 })
            return !cells.isEmpty && different.count == cells.count && table.columns.count { $0 == table.columns[index] } == 1
        }.map { table.columns[$0] }
    }

    /// What a column holds, for choosing a row.
    public static func keys(in column: String, of table: DataTable) -> [String] {
        guard let index = table.columns.firstIndex(of: column) else { return [] }
        return table.rows.map { $0[index] }.filter(isKey)
    }

    private static func isKey(_ cell: String) -> Bool {
        cell != "NA" && !cell.allSatisfy(\.isWhitespace) && DataText.singleLine(cell) == cell && !cell.unicodeScalars.contains { $0.value < 0x20 }
    }

    /// The columns that have the names of placeholders, no matter how these are written: `IP Address` fits `ip_address`.
    public static func matches(for names: [String], in table: DataTable) -> [String: String] {
        func plain(_ name: String) -> String {
            let letters = name.lowercased().unicodeScalars.filter { $0.properties.isAlphabetic || $0.properties.numericType != nil }
            return String(String.UnicodeScalarView(letters))
        }
        var found: [String: String] = [:]
        for name in names {
            found[name] = table.columns.first { $0 == name } ?? table.columns.first { !plain(name).isEmpty && plain($0) == plain(name) }
        }
        return found
    }

    private static func quoted(_ text: String) -> String { "\"" + text.replacing("\"", with: "\"\"") + "\"" }
    private func query(for column: String) -> String { "\(Self.quoted(column)) WHERE \(Self.quoted(keyColumn)) = \(Self.quoted(key))" }

    /// A name for a query, such as `nas01_ip`.
    fileprivate static func name(_ key: String, _ column: String) -> String {
        var out = ""
        for scalar in "\(key)_\(column)".unicodeScalars {
            if DataNames.isNamePart(scalar), scalar != "_" { out.unicodeScalars.append(scalar) } else if !out.hasSuffix("_") { out += "_" }
        }
        return out
    }

    /// Reads a query that was made here. Nil for any other.
    fileprivate static func parts(of query: DataQuery) -> (column: String, keyColumn: String, key: String)? {
        guard let parsed = try? TableQuery(query.query), parsed.any.count == 1, parsed.any[0].count == 1,
              !parsed.isUnique, parsed.sort == nil else { return nil }
        let condition = parsed.any[0][0]
        return condition.comparison == .equal ? (parsed.column, condition.column, condition.value) : nil
    }

    /// Adds the queries that are not there yet.
    /// - Returns: the new links, and the variable of each placeholder.
    fileprivate func linked(_ links: [DataLink], _ source: DataSource) throws(DataError) -> (links: [DataLink], values: [String: String]) {
        var links = links, values: [String: String] = [:]
        for (field, column) in columns.sorted(by: { $0.key < $1.key }) {
            guard let link = links.first(where: { $0.alias == alias }) else { throw DataError("There is no linked file \"\(alias)\".") }
            let text = query(for: column)
            if let known = link.queries.first(where: { $0.query == text && $0.table == table }) {
                values[field] = link.key(known.name)
                continue
            }
            let stem = Self.name(key, column)
            var name = stem, number = 2
            while link.queries.contains(where: { $0.name == name }) || source.values[name] != nil { name = "\(stem)_\(number)"; number += 1 }
            let query = DataQuery(name: name, table: table, query: text)
            if let problem = links.problem(with: query, alias: alias, replacing: nil, source: source) { throw DataError(problem) }
            links = links.setting(query, alias: alias, replacing: nil, source: source)
            values[field] = link.key(name)
        }
        return (links, values)
    }
}

public extension Drawing {
    /// The row that a picture shows, or nil if it is not linked to one.
    func row(of shape: DrawingShape) -> ImageRow? {
        var row: ImageRow?
        for (field, key) in shape.fieldValues.sorted(by: { $0.key < $1.key }) {
            guard let query = query(key), let parts = ImageRow.parts(of: query) else { continue }
            let alias = DataNames.alias(of: key)
            if row == nil { row = ImageRow(alias: alias, table: query.table, keyColumn: parts.keyColumn, key: parts.key, columns: [:]) }
            if row?.alias == alias, row?.key == parts.key { row?.columns[field] = parts.column }
        }
        return row
    }

    private func query(_ key: String) -> DataQuery? {
        data.first { $0.alias == DataNames.alias(of: key) }.flatMap { link in link.queries.first { link.key($0.name) == key } }
    }

    /// Fills the placeholders of a picture from a row, or empties them.
    ///
    /// Queries that were made for the row it had before go too, unless something else uses them.
    /// - Parameter row: the row and the content of its file, or nil for none.
    func linking(_ id: String, to row: (ImageRow, DataSource)?) throws(DataError) -> [EditCommand] {
        guard var shape = shape(id) else { return [] }
        let old = Set(shape.fieldValues.values)
        var links = data
        shape.fieldValues = [:]
        if let (row, source) = row { (links, shape.fieldValues) = try row.linked(data, source) }
        let new = applying([.update(.shape(shape))])
        for key in old.subtracting(shape.fieldValues.values).sorted() where !new.uses(key) {
            guard let query = query(key), let parts = ImageRow.parts(of: query), query.name.hasPrefix(ImageRow.name(parts.key, parts.column)) else { continue }
            links = links.removingQuery(query.name, alias: DataNames.alias(of: key))
        }
        return (links == data ? [] : [.setData(links)]) + (shape == self.shape(id) ? [] : [.update(.shape(shape))])
    }

    private func uses(_ key: String) -> Bool {
        pages.flatMap(\.objects).contains { object in
            if object.label.text.contains("%\(key)%") { return true }
            guard case let .shape(shape) = object else { return false }
            return shape.fieldValues.values.contains(key)
        }
    }
}
