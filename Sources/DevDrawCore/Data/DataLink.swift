/// A data file that a drawing takes values from, with the values it had when it was last read.
public struct DataLink: Equatable, Sendable, Identifiable {
    /// The first part of `%alias.name%`.
    public let alias: String
    /// Relative to the folder of the drawing.
    public var path: String
    public internal(set) var queries: [DataQuery] = []
    /// The last loaded values by name, without the alias. The results of queries are among them.
    public internal(set) var values: [String: String] = [:]
    var extra: [JSONMember] = []

    public var id: String { alias }

    public init(alias: String, path: String) {
        self.alias = alias
        self.path = path
    }

    public func key(_ name: String) -> String { alias + "." + name }
}

/// A named result of a query on one of the tables of a file.
public struct DataQuery: Equatable, Sendable {
    public var name: String
    /// Empty for the table that is the file itself.
    public var table: String
    public var query: String
    var extra: [JSONMember] = []

    public init(name: String, table: String, query: String) {
        self.name = name
        self.table = table
        self.query = query
    }

    /// The matches in one text, or nil if there are none. Fails if the query cannot be run.
    public func evaluate(on source: DataSource) throws(DataError) -> String? {
        let query = try TableQuery(query)
        guard let table = source.tables[table] else {
            throw DataError(table.isEmpty ? "The file is not a table." : "There is no table \"\(table)\" in the file.")
        }
        let cells = try query.run(on: table)
        return cells.isEmpty ? nil : cells.joined(separator: ", ")
    }
}

public extension DataLink {
    /// More values than any drawing needs. It keeps a huge file from ending up inside the drawing.
    static let maxValues = 10000

    /// Takes the values of a file that was read.
    ///
    /// A name that is gone from the file and a query without a match have no value afterwards. A query that cannot be run keeps its old one.
    /// - Returns: what went wrong, by key.
    mutating func take(_ source: DataSource) throws(DataError) -> [String: String] {
        guard source.values.count <= Self.maxValues else {
            throw DataError("The file has \(source.values.count) values. At most \(Self.maxValues) can be used. Use a table and queries instead.")
        }
        var new = source.values.mapValues(DataText.singleLine)
        var errors: [String: String] = [:]
        for query in queries {
            new[query.name] = nil
            do {
                new[query.name] = try query.evaluate(on: source).map(DataText.singleLine)
            } catch {
                errors[key(query.name)] = error.message
                new[query.name] = values[query.name]
            }
        }
        values = new
        return errors
    }
}

enum DataText {
    /// Strings in a drawing hold no control characters, so line breaks and tabs inside a value become spaces.
    static func singleLine(_ text: String) -> String {
        let clean = LabelSource.normalized(text)
        return clean.contains("\n") ? clean.replacing("\n", with: " ") : clean
    }
}

public extension Collection<DataLink> {
    /// Why an alias cannot be used for another file, or nil if it can.
    func problem(withNewAlias alias: String) -> String? {
        DataNames.problem(withAlias: alias) ?? (contains { $0.alias == alias } ? "Another file uses \"\(alias)\"." : nil)
    }
}

public extension [DataLink] {
    /// Why a query cannot be saved, or nil if it can.
    /// - Parameter old: the name of the query that it replaces.
    func problem(with query: DataQuery, alias: String, replacing old: String?, source: DataSource) -> String? {
        if let problem = DataNames.problem(withName: query.name) { return problem }
        let isTaken = first { $0.alias == alias }?.queries.contains { $0.name == query.name && $0.name != old } == true
        if isTaken || source.values[query.name] != nil { return "\"\(alias).\(query.name)\" is already used." }
        do { _ = try query.evaluate(on: source) } catch { return error.message }
        return nil
    }

    /// Adds or replaces a query and stores its value.
    func setting(_ query: DataQuery, alias: String, replacing old: String?, source: DataSource) -> [DataLink] {
        map { link in
            guard link.alias == alias else { return link }
            var link = link
            if let index = link.queries.firstIndex(where: { $0.name == old }) { link.queries[index] = query } else { link.queries.append(query) }
            if let old { link.values[old] = nil }
            link.values[query.name] = (try? query.evaluate(on: source)).flatMap(\.self).map(DataText.singleLine)
            return link
        }
    }

    func removingQuery(_ name: String, alias: String) -> [DataLink] {
        map { link in
            guard link.alias == alias else { return link }
            var link = link
            link.queries.removeAll { $0.name == name }
            link.values[name] = nil
            return link
        }
    }
}

/// The outcome of reading the linked files again. What failed keeps its old values, and `errors` says why.
public struct DataReload: Equatable, Sendable {
    public private(set) var links: [DataLink]
    /// Why values are out of date, by alias for a whole file or by `alias.name` for one query.
    public private(set) var errors: [String: String] = [:]
    /// What a file holds that labels cannot use, by alias.
    public private(set) var problems: [String: [String]] = [:]
    public private(set) var sources: [String: DataSource] = [:]

    /// - Parameter texts: what was read, by alias. Links that are not in it stay as they are.
    public init(_ links: [DataLink], texts: [String: Result<String, DataFileError>]) {
        self.links = links
        for (index, link) in links.enumerated() {
            guard let text = texts[link.alias] else { continue }
            do {
                let source = try DataSource(fileName: link.path, text: text.mapError(\.asDataError).get())
                var new = link
                try errors.merge(new.take(source)) { $1 }
                self.links[index] = new
                sources[link.alias] = source
                if !source.problems.isEmpty { problems[link.alias] = source.problems }
            } catch { errors[link.alias] = error.message }
        }
    }
}

// MARK: In the file

extension DataLink {
    static let expectation = "a list of files, each with its own alias, such as {\"alias\": \"m\", \"path\": \"results.json\", \"values\": {\"n\": \"120\"}}"

    /// Nil if anything in the list cannot be used. Then the whole list is kept in the file as it is.
    static func list(_ value: JSONValue) -> [DataLink]? {
        guard let items = value.array else { return nil }
        let links = items.compactMap(DataLink.init)
        guard links.count == items.count, Set(links.map(\.alias)).count == links.count else { return nil }
        return links
    }

    private init?(_ value: JSONValue) {
        guard case let .object(members) = value, let alias = value["alias"]?.string, DataNames.problem(withAlias: alias) == nil,
              let path = value["path"]?.string else { return nil }
        self.init(alias: alias, path: path)
        switch value["queries"] {
        case nil: break
        case let .array(items):
            queries = items.compactMap(DataQuery.init)
            guard queries.count == items.count, Set(queries.map(\.name)).count == queries.count else { return nil }
        default: return nil
        }
        switch value["values"] {
        case nil: break
        case let .object(members):
            for member in members {
                guard DataNames.isPath(member.key), let text = member.value.string else { return nil }
                values[member.key] = text
            }
        default: return nil
        }
        extra = members.filter { !["alias", "path", "queries", "values"].contains($0.key) }
    }

    /// Problems that do not keep the link from being read.
    var issues: [DrawingIssue] {
        var found: [DrawingIssue] = []
        func report(_ what: String, _ message: String) { found.append(DrawingIssue(.error, "\(what): \(message)")) }
        if DataPath.isAbsolute(path) {
            report("The data file \"\(alias)\"", DataFileError.absolutePath.message)
        } else if !DataSource.extensions.contains(DataPath.fileExtension(of: path)) {
            report("The data file \"\(alias)\"", DataFileError.notADataFile.message)
        }
        for query in queries { do { _ = try TableQuery(query.query) } catch { report("The query \"\(key(query.name))\"", error.message) } }
        return found
    }

    /// One line for the link, one for each query and one for each value, so that a reload gives a small diff.
    func text(indent: String) -> String {
        var head = [JSONMember("alias", .string(alias)), JSONMember("path", .string(path))]
        head += extra
        var out = indent + "{" + head.map(\.compactText).joined(separator: ", ")
        if !queries.isEmpty {
            out += ", \"queries\": [\n" + queries.map { indent + "  " + $0.json.compactText }.joined(separator: ",\n") + "\n" + indent + "]"
        }
        if !values.isEmpty {
            let sorted = values.sorted { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }
            out += ", \"values\": {\n"
            out += sorted.map { indent + "  " + JSONMember($0.key, .string($0.value)).compactText }.joined(separator: ",\n") + "\n" + indent + "}"
        }
        return out + "}"
    }
}

private extension DataQuery {
    init?(_ value: JSONValue) {
        guard case let .object(members) = value, let name = value["name"]?.string, DataNames.problem(withName: name) == nil,
              let query = value["query"]?.string else { return nil }
        self.init(name: name, table: "", query: query)
        if let found = value["table"] {
            guard let table = found.string else { return nil }
            self.table = table
        }
        extra = members.filter { !["name", "table", "query"].contains($0.key) }
    }

    var json: JSONValue {
        var fields = FieldWriter()
        fields.add("name", .string(name))
        if !table.isEmpty { fields.add("table", .string(table)) }
        fields.add("query", .string(query))
        fields.add(extra: extra)
        return .object(fields.members)
    }
}
