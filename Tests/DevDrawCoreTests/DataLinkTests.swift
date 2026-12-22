@testable import DevDrawCore
import Testing

struct DataLinkTests {
    private let links = [
        DataFixtures.link("m", "results.json", queries: [DataQuery(name: "y", table: "rows", query: "est WHERE term = \"y\"")]),
        DataFixtures.link("s", "models.csv", ["bad": "old", "none": "old"], queries: [
            DataQuery(name: "ms", table: "", query: "est WHERE State = \"MS\""),
            DataQuery(name: "none", table: "", query: "est WHERE year = 1"),
            DataQuery(name: "bad", table: "", query: "nope"),
        ]),
    ]
    private let texts: [String: Result<String, DataFileError>] = ["m": .success(DataFixtures.json), "s": .success(DataFixtures.csv)]

    // MARK: Reloading, as in ModDrawIO's store tests

    @Test func aReloadStoresTheValues() {
        let reload = DataReload(links, texts: texts)
        let values = LabelVariables(reload.links)
        #expect(values.value(of: "m.beta") == "0.50")
        #expect(values.value(of: "m.label") == "a & <b>")
        #expect(values.value(of: "m.y") == "1e-5")
        #expect(values.value(of: "s.ms") == "0.50, 1e-5")
        // No match is missing data. A query that cannot run keeps its value.
        #expect(values.value(of: "s.none") == nil)
        #expect(values.value(of: "s.bad") == "old")
        #expect(reload.errors.keys.sorted() == ["s.bad"])
        #expect(reload.problems["m"]?.count == 2)
        #expect(values.isLinked("s.none"))
        #expect(!values.isLinked("other.x"))
    }

    /// Other than in ModDrawIO, the old value stays visible; the app marks it as out of date.
    @Test func aFileThatCannotBeReadKeepsItsValues() {
        let loaded = DataReload(links, texts: texts).links
        let failed = DataReload(loaded, texts: ["m": .failure(.notFound), "s": texts["s"] ?? .failure(.notFound)])
        #expect(failed.links == loaded)
        #expect(failed.errors["m"] == "The file was not found.")
        let broken = DataReload(loaded, texts: ["m": .success("{")])
        #expect(broken.links == loaded)
        #expect(broken.errors.keys.sorted() == ["m"])
        #expect(DataReload(loaded, texts: [:]).errors.isEmpty)
    }

    @Test func aNameThatIsGoneFromTheFileHasNoValue() {
        let reload = DataReload([DataFixtures.link("m", "x.json", ["a": "1", "b": "2"]), DataFixtures.link("mm", "y.json", ["a": "3"])],
                                texts: ["m": .success("{\"a\": 5}")])
        #expect(reload.links.map(\.values) == [["a": "5"], ["a": "3"]])
    }

    @Test func aFileWithTooManyValuesIsRefused() {
        let json = "{" + (0 ... DataLink.maxValues).map { "\"a\($0)\": 1" }.joined(separator: ",") + "}"
        let reload = DataReload([DataFixtures.link("m", "x.json", ["a": "1"])], texts: ["m": .success(json)])
        #expect(reload.links[0].values == ["a": "1"])
        #expect(reload.errors["m"]?.contains("10001") == true)
    }

    @Test func aliasesAndQueriesAreChecked() throws {
        #expect(links.problem(withNewAlias: "m")?.contains("Another file") == true)
        #expect(links.problem(withNewAlias: "lengths")?.contains("reserved") == true)
        #expect(links.problem(withNewAlias: "mm") == nil)
        let source = try DataFixtures.results()
        func problem(_ name: String, _ query: String, replacing old: String? = nil) -> String? {
            links.problem(with: DataQuery(name: name, table: "rows", query: query), alias: "m", replacing: old, source: source)
        }
        #expect(problem("new", "est") == nil)
        #expect(problem("y", "est") == "\"m.y\" is already used.")
        #expect(problem("y", "est", replacing: "y") == nil)
        #expect(problem("beta", "est")?.contains("already used") == true)
        #expect(problem("a b", "est") != nil)
        #expect(problem("new", "nope")?.contains("no column") == true)
    }

    @Test func queriesCanBeReplacedAndRemoved() throws {
        let source = try DataFixtures.results()
        let renamed = links.setting(DataQuery(name: "z", table: "rows", query: "se WHERE term = \"y\""), alias: "m", replacing: "y", source: source)
        #expect(renamed[0].queries.map(\.name) == ["z"])
        #expect(renamed[0].values == ["z": "2.0"])
        #expect(renamed[1] == links[1])
        let removed = renamed.removingQuery("z", alias: "m")
        #expect(removed[0].queries.isEmpty && removed[0].values.isEmpty)
    }

    // MARK: The file

    static let canonical = #"""
    {
      "format": "devdraw",
      "version": 1,
      "data": [
        {"alias": "m", "path": "../data/results.json", "color": "red", "queries": [
          {"name": "y", "table": "rows", "query": "est WHERE term = \"y\"", "note": 1},
          {"name": "all", "query": "est"}
        ], "values": {
          "beta": "0.50",
          "fit.r2": "a \\ \"b\"",
          "y": "1e-5"
        }},
        {"alias": "s", "path": "models.csv"}
      ],
      "pages": [
        {
          "id": "p",
          "objects": []
        }
      ]
    }

    """#

    @Test func theFileKeepsItsBytes() throws {
        let result = DrawingReader.read(Array(Self.canonical.utf8))
        #expect(result.issues == [])
        let drawing = try #require(result.drawing)
        #expect(drawing.data[0].values["y"] == "1e-5")
        #expect(String(decoding: DrawingWriter.write(drawing), as: UTF8.self) == Self.canonical)
    }

    @Test("A list that cannot be used is reported and kept", arguments: [
        #"1"#, #"[1]"#, #"[{"alias": "id", "path": "a.csv"}]"#, #"[{"alias": "a"}]"#, #"[{"alias": "a", "path": "a.csv", "values": {"x": 1}}]"#,
        #"[{"alias": "a", "path": "a.csv"}, {"alias": "a", "path": "b.csv"}]"#,
        #"[{"alias": "a", "path": "a.csv", "queries": [{"name": "b c", "query": "x"}]}]"#,
        #"[{"alias": "a", "path": "a.csv", "values": {"b c": "1"}}]"#,
    ])
    func badList(data: String) throws {
        let result = DrawingReader.read(Make.file("", extra: "\"data\": \(data), "))
        let drawing = try #require(result.drawing)
        #expect(result.issues.map(\.severity) == [.error])
        #expect(result.issues[0].message.contains("\"data\" must be"))
        #expect(String(decoding: DrawingWriter.write(drawing), as: UTF8.self).contains("\"data\": " + data))
    }

    @Test("Links that could never work are reported", arguments: [
        (#"{"alias": "a", "path": "/etc/a.csv"}"#, "must be relative"), (#"{"alias": "a", "path": "a.txt"}"#, "Only .csv, .json and .jsonc"),
        (#"{"alias": "a", "path": "a.csv", "queries": [{"name": "q", "query": "x WHERE"}]}"#, "a.q"),
    ])
    func badLink(link: String, message: String) {
        let result = DrawingReader.read(Make.file("", extra: "\"data\": [\(link)], "))
        #expect(result.issues.map(\.severity) == [.error])
        #expect(result.issues.first?.message.contains(message) == true)
    }

    // MARK: Undo

    @Test func changingTheDataIsOneUndoStep() throws {
        var history = try EditHistory(Make.drawing(Make.box("a")))
        try history.perform([.setData(links)])
        try history.perform([.setData(DataReload(links, texts: texts).links)])
        #expect(history.drawing.variables.value(of: "m.beta") == "0.50")
        history.undo()
        #expect(history.drawing.data == links)
        history.undo()
        #expect(history.drawing.data.isEmpty)
        history.redo()
        #expect(history.drawing.data == links)
    }

    @Test func dataThatCouldNotBeReadBackIsRefused() throws {
        var history = try EditHistory(Make.drawing(Make.box("a")))
        #expect(throws: EditError.invalidData(alias: "m")) { try history.perform([.setData([links[0], links[0]])]) }
        #expect(throws: EditError.invalidData(alias: "a b")) { try history.perform([.setData([DataLink(alias: "a b", path: "a.csv")])]) }
        #expect(throws: EditError.invalidData(alias: "m")) { try history.perform([.setData([DataFixtures.link("m", "a.csv", ["x y": "1"])])]) }
    }
}
