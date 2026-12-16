@testable import DevDrawCore

/// The data files of ModDrawIO's tests.
enum DataFixtures {
    static let csv = """
    State,year,n,est,p,note
    MS,2020,10,0.50,<0.001,"a, b"
    MS,2021,9,1e-5,0.04,"say ""hi\"""
    VA,2020,NA,-0.30,0.2,
    VA,2021,100,2.0,NA,<b>x</b>

    """

    static let json = """
    {
      "n": 120, "beta": 0.50, "p": 1e-5, "ok": true, "none": null,
      "label": "a & <b>",
      "fit": {"r2": [0.90], "df": {"model": 3}},
      "one": [{"x": 1.10}],
      "ci": [0.10, 0.90],
      "bad name": 1,
      "empty": [],
      "rows": [{"term": "x", "est": 0.50}, {"term": "y", "est": 1e-5, "se": 2.0}, {"term": "z"}]
    }
    """

    static func models() throws -> DataSource { try DataSource(fileName: "models.csv", text: csv) }
    static func results() throws -> DataSource { try DataSource(fileName: "results.json", text: json) }

    static func link(_ alias: String, _ path: String = "data.json", _ values: [String: String] = [:], queries: [DataQuery] = []) -> DataLink {
        var link = DataLink(alias: alias, path: path)
        link.values = values
        link.queries = queries
        return link
    }
}
