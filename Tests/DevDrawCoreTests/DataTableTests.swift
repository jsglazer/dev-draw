@testable import DevDrawCore
import Testing

/// The cases of ModDrawIO's csv, query, source and names tests, with the same results.
struct DataTableTests {
    // MARK: CSV

    @Test func readsQuotesCommasLineBreaksAndAByteOrderMarkWithoutChangingValues() throws {
        let table = try CSVReader.table("\u{FEFF}a,\"b \"\"c\"\"\"\r\n 1 ,\"x,\ny\"\r\n0.50,\r\n\r\n")
        #expect(table == DataTable(columns: ["a", "b \"c\""], rows: [[" 1 ", "x,\ny"], ["0.50", ""]]))
    }

    @Test func aQuotedEmptyFieldIsARecordOfItsOwn() throws {
        #expect(try CSVReader.table("a\n\"\"\nx").rows == [[""], ["x"]])
    }

    @Test func oldMacLineEndsWork() throws {
        #expect(try CSVReader.table("a,b\r1,2\r").rows == [["1", "2"]])
    }

    @Test("Text that is not well formed is refused, with the line", arguments: [
        ("", "empty"),
        ("a,b\n\"1\n2\",3\n4", "Line 4 has 1 fields, the header has 2"),
        ("a\n\"x", "line 2 has no closing quote"),
        ("a\n\"x\"y", "Line 2 has text after a closing quote"),
    ])
    func badCSV(text: String, message: String) throws {
        let error = try #require(throws: DataError.self) { try CSVReader.table(text) }
        #expect(error.message.contains(message))
    }

    // MARK: Queries

    private func run(_ query: String) throws -> [String] {
        try TableQuery(query).run(on: #require(DataFixtures.models().tables[""]))
    }

    @Test("Queries", arguments: [
        ("est", ["0.50", "1e-5", "-0.30", "2.0"]),
        ("est WHERE State = \"MS\" AND year = 2020", ["0.50"]),
        ("est WHERE State = \"VA\" AND year = 2021 OR State = \"MS\" AND year = 2020", ["0.50", "2.0"]),
        ("est where State = 'VA' or year > 2020 and n < 10", ["1e-5", "-0.30", "2.0"]),
        // Numbers are compared as numbers, other values as case-sensitive text.
        ("n WHERE n > 9", ["10", "100"]),
        ("est WHERE est = 0.5", ["0.50"]),
        ("est WHERE est <= 0.00001", ["1e-5", "-0.30"]),
        ("est WHERE State = \"ms\"", []),
        // NA and blanks match only an explicit condition.
        ("State WHERE n = \"NA\"", ["VA"]),
        ("year WHERE note = \"\"", ["2020"]),
        ("n WHERE n != 10", ["9", "100"]),
        ("n WHERE n != \"NA\"", ["10", "9", "100"]),
        ("n WHERE n < 1000", ["10", "9", "100"]),
        ("State UNIQUE", ["MS", "VA"]),
        ("n SORT n", ["9", "10", "100", "NA"]),
        ("n SORT n ASC", ["9", "10", "100", "NA"]),
        ("n SORT n DESC", ["100", "10", "9", "NA"]),
        ("State WHERE year = 2020 UNIQUE SORT State DESC", ["VA", "MS"]),
        ("est WHERE year = 1999", []),
    ])
    func query(text: String, expected: [String]) throws {
        #expect(try run(text) == expected)
    }

    @Test func numbersSortBeforeTextAndBlanksLast() throws {
        let table = DataTable(columns: ["a"], rows: [["b"], [""], ["2"], ["a"], ["10"]])
        #expect(try TableQuery("a SORT a").run(on: table) == ["2", "10", "a", "b", ""])
    }

    @Test func namesAndValuesCanBeQuoted() throws {
        let table = DataTable(columns: ["p value", "where"], rows: [["1", "a \"b\""]])
        #expect(try TableQuery("`p value` WHERE \"where\" = \"a \"\"b\"\"\"").run(on: table) == ["1"])
        #expect(try TableQuery("est WHERE term = \"y\"").run(on: #require(DataFixtures.results().tables["rows"])) == ["1e-5"])
    }

    /// A p-value that R has written as `<0.001` is text, not a small number.
    @Test func comparisons() {
        #expect(!TableQuery.matches("<0.001", .less, "0.05"))
        #expect(TableQuery.matches("<0.001", .equal, "<0.001"))
        #expect(TableQuery.matches("b", .greater, "B"))
        #expect(!TableQuery.matches("b", .greater, "") && !TableQuery.matches("Z", .greater, "NA") && TableQuery.matches("b", .notEqual, ""))
        #expect(TableQuery.matches("5.", .equal, ".5e1"))
        #expect(!TableQuery.matches("0x10", .equal, "16"))
        #expect(TableQuery.number("inf") == nil && TableQuery.number("1e") == nil && TableQuery.number(" -.5E+2 ") == -50)
    }

    @Test("A malformed query says what is wrong", arguments: [
        ("", "Expected a column name at the start"),
        ("est WHERE", "in the condition"),
        ("est WHERE year", "Expected one of"),
        ("est WHERE year = ", "a number or text in quotes"),
        ("est WHERE State = MS", "in quotes"),
        ("est WHERE State = \"MS", "Cannot read"),
        ("est WHERE (year = 1)", "Expected"),
        ("est WHERE year ! 1", "Cannot read"),
        ("est SORT", "after SORT"),
        ("est SORT n UNIQUE", "should end here"),
        ("est, n", "should end"),
        ("est WHERE year = 1 AND", "in the condition"),
        ("nope", "no column \"nope\""),
        ("est SORT nope", "no column"),
    ])
    func badQuery(text: String, message: String) throws {
        let error = try #require(throws: DataError.self) { try run(text) }
        #expect(error.message.contains(message))
    }

    @Test func aColumnThatExistsTwiceIsRefused() throws {
        let error = try #require(throws: DataError.self) { try TableQuery("a").run(on: DataTable(columns: ["a", "a"], rows: [])) }
        #expect(error.message.contains("More than one column"))
    }

    // MARK: JSON

    @Test func jsonValuesKeepTheTextOfTheFile() throws {
        #expect(try DataFixtures.results().values == [
            "n": "120", "beta": "0.50", "p": "1e-5", "ok": "true", "none": "NA", "label": "a & <b>", "fit.r2": "0.90", "fit.df.model": "3",
            "one.x": "1.10", "ci": "0.10, 0.90",
        ])
    }

    @Test func jsonRowsAreTables() throws {
        let tables = try DataFixtures.results().tables
        #expect(tables["rows"] == DataTable(columns: ["term", "est", "se"], rows: [["x", "0.50", "NA"], ["y", "1e-5", "2.0"], ["z", "NA", "NA"]]))
        #expect(tables["one"] == DataTable(columns: ["x"], rows: [["1.10"]]))
        #expect(try DataSource(fileName: "a.json", text: "[{\"a\":1},{\"a\":2}]").tables.keys.sorted() == [""])
    }

    @Test func namesThatALabelCannotHoldAreReported() throws {
        #expect(try DataFixtures.results().problems == ["\"bad name\" cannot be used as a name in a label.", "empty is an empty list."])
    }

    @Test func aCSVFileIsOneTableWithoutValues() throws {
        let source = try DataFixtures.models()
        #expect(source.values.isEmpty)
        #expect(source.tables[""]?.rows[1] == ["MS", "2021", "9", "1e-5", "0.04", "say \"hi\""])
    }

    @Test func otherFilesAndInvalidJSONAreRefused() throws {
        #expect(throws: DataError("Only .csv, .json and .jsonc files can be linked.")) { try DataSource(fileName: "a.txt", text: "{}") }
        let error = try #require(throws: DataError.self) { try DataSource(fileName: "a.json", text: "{\n\"a\": NaN}") }
        #expect(error.message.contains("Line 2"))
        #expect(try DataSource(fileName: "a.json", text: "{\"a\": \"x\\ny\"}").values == ["a": "x\ny"])
    }

    // MARK: Names

    @Test("Names that can be used", arguments: ["sales.q1", "m.fit.df.model", "m_1.p-value", "m.2020", "año.n"])
    func goodKey(key: String) { #expect(DataNames.isKey(key)) }

    @Test("Reserved and invalid aliases", arguments: [
        "lengths", "width", "heights", "pagecount2", "pagenumber", "id", "date", "time", "timestamp", "page", "filename", "devdraw", "", "1a", "a b", "a%",
        "a{", "a}", "a\"", "a'", "a=", "a;", "a:b", "a<",
    ])
    func badAlias(alias: String) {
        #expect(DataNames.problem(withAlias: alias) != nil)
        #expect(!DataNames.isKey(alias + ".x"))
    }

    @Test func otherNames() {
        #expect(DataNames.problem(withAlias: "a.b") != nil)
        #expect(DataNames.problem(withAlias: "pages") == nil)
        for name in ["", "p value", "a%", "a.b", "a=b", "a;b", "Pr(>|t|)"] { #expect(DataNames.problem(withName: name) != nil, "\(name)") }
        #expect(!DataNames.isKey("sales"))
        #expect(!DataNames.isKey("sales."))
    }

    @Test func suggestsAnAlias() {
        #expect(DataNames.suggestedAlias(for: "/a/b/My results (2).csv", taken: []) == "My_results_2_")
        #expect(DataNames.suggestedAlias(for: "/a/lengths.csv", taken: []) == "data_lengths")
        #expect(DataNames.suggestedAlias(for: "/a/2020.csv", taken: []) == "data_")
        #expect(DataNames.suggestedAlias(for: "/a/m.json", taken: ["m", "m2"]) == "m3")
    }
}
