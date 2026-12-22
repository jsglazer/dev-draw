/// What a data file holds: named values and tables, all as text exactly as written in the file.
public struct DataSource: Equatable, Sendable {
    /// Keys are names, or paths such as `fit.r2` for values inside other objects.
    public private(set) var values: [String: String] = [:]
    /// The name of a table is empty for the file itself, and the path for a table inside a JSON file.
    public private(set) var tables: [String: DataTable] = [:]
    /// What the file holds that labels cannot use.
    public private(set) var problems: [String] = []

    /// What R writes for a missing value.
    private static let missing = "NA"
    static let extensions = ["csv", "json", "jsonc"]

    public init(fileName: String, text: String) throws(DataError) {
        switch DataPath.fileExtension(of: fileName) {
        case "csv": tables[""] = try CSVReader.table(text)
        case "json": try collect(Node(Self.json(Array(text.utf8))), "")
        case "jsonc": try collect(Node(Self.json(JSONComments.removed(from: Array(text.utf8)))), "")
        default: throw DataFileError.notADataFile.asDataError
        }
    }

    private static func json(_ bytes: [UInt8]) throws(DataError) -> JSONValue {
        do {
            let parsed = try JSONParser.parse(bytes)
            // Escaped line breaks and tabs are normal in data. Only an escape that JSON does not know is an error.
            if let damage = parsed.damage.first(where: { $0.cause == .invalidEscape }) {
                throw DataError("Line \(damage.line): A backslash is not doubled.")
            }
            return parsed.root
        } catch let error as JSONSyntaxError {
            throw DataError("Line \(error.line): \(error.message)")
        } catch let error as DataError {
            throw error
        } catch { throw DataError("The file cannot be read as JSON.") }
    }

    /// JSON with every single value as text. Numbers are the characters in the file.
    private enum Node {
        case text(String)
        case list([Node])
        case object([(name: String, value: Node)])

        init(_ value: JSONValue) {
            switch value {
            case .null: self = .text(DataSource.missing)
            case let .bool(value): self = .text(value ? "true" : "false")
            case let .number(text), let .string(text): self = .text(text)
            case let .array(items): self = .list(items.map(Node.init))
            case let .object(members): self = .object(members.map { ($0.key, Node($0.value)) })
            }
        }

        var text: String? { if case let .text(text) = self { text } else { nil } }
        var isObject: Bool { if case .object = self { true } else { false } }

        /// The items of a list that holds only single values, in one text.
        static func joined(_ items: [Node]) -> String? {
            let texts = items.compactMap(\.text)
            return texts.count == items.count ? texts.joined(separator: ", ") : nil
        }
    }

    private static func join(_ path: String, _ name: String) -> String { path.isEmpty ? name : path + "." + name }

    private mutating func collect(_ node: Node, _ path: String) {
        switch node {
        case let .text(text): add(text, path)
        case let .list(items):
            let isTable = !items.isEmpty && items.allSatisfy(\.isObject)
            if isTable { tables[path] = Self.table(items) }
            // R's jsonlite writes single values as lists of one item. A data frame with one row looks the same, so it is a table as well as values.
            if items.count == 1 {
                collect(items[0], path)
            } else if items.count > 1, let text = Node.joined(items) {
                add(text, path)
            } else if !isTable {
                problems.append("\(path.isEmpty ? "The file" : path) is an \(items.isEmpty ? "empty" : "unsupported") list.")
            }
        case let .object(members):
            for (name, value) in members {
                if DataNames.problem(withName: name) == nil {
                    collect(value, Self.join(path, name))
                } else {
                    problems.append("\"\(Self.join(path, name))\" cannot be used as a name in a label.")
                }
            }
        }
    }

    private mutating func add(_ value: String, _ path: String) {
        if path.isEmpty { problems.append("The file has a value without a name.") } else { values[path] = value }
    }

    /// Rows can have different fields, because jsonlite leaves out NA. Fields inside other fields become columns with dotted names.
    private static func table(_ items: [Node]) -> DataTable {
        var columns: [String] = []
        var known: Set<String> = []
        let records = items.map { item in
            var record: [String: String] = [:]
            flatten(item, "") { name, value in
                record[name] = value
                if known.insert(name).inserted { columns.append(name) }
            }
            return record
        }
        return DataTable(columns: columns, rows: records.map { record in columns.map { record[$0] ?? missing } })
    }

    private static func flatten(_ node: Node, _ path: String, _ add: (String, String) -> Void) {
        switch node {
        case let .text(text): add(path, text)
        case let .list(items):
            if items.count == 1 { flatten(items[0], path, add) } else if items.count > 1, let text = Node.joined(items) { add(path, text) }
        case let .object(members): for (name, value) in members { flatten(value, join(path, name), add) }
        }
    }
}
