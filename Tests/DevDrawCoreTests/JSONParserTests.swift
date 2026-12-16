@testable import DevDrawCore
import Testing

struct JSONParserTests {
    private func parse(_ text: String) throws(JSONSyntaxError) -> ParsedJSON { try JSONParser.parse(Array(text.utf8)) }

    @Test func numbersAndOrderSurvive() throws {
        let text = #"{"z": 0.50, "a": 1e-5, "n": -0, "big": 12345678901234567890, "list": [true, false, null, {}, []], "é": "😀/\"\\"}"#
        #expect(try parse(text).root.compactText == text)
    }

    @Test func unicodeEscapesAreRead() throws {
        #expect(try parse(#""é 😀 \/ \"""#).root == .string("é 😀 / \""))
        #expect(try parse("\u{FEFF}{}").root == .object([]))
    }

    @Test(arguments: [
        "", "  ", "{", "[1", "[1,]", "{\"a\" 1}", "{\"a\": 1,}", "{\"a\": 1 \"b\": 2}", "{a: 1}", "[1] 2", "\"abc", "\"abc\\", "\"\\u12", "tru", "nul", "01",
        "1.",
        "-",
        "1e", ".5", "+1", "NaN", "Infinity", "'a'", "// comment\n1", "{\"a\": 1, \"a\": 2}",
    ])
    func malformedTextIsRefused(_ text: String) {
        #expect(throws: JSONSyntaxError.self) { try parse(text) }
    }

    @Test func errorsNameTheLineAndObject() {
        let error = #expect(throws: JSONSyntaxError.self) { try parse("{\n\"id\": \"a\",\n\"x\": }") }
        #expect(error?.line == 3)
        #expect(error?.objectID == "a")
    }

    @Test func textThatIsNotUTF8IsRefused() {
        #expect(throws: JSONSyntaxError.self) { try JSONParser.parse([0x22, 0xFF, 0x22]) }
    }

    @Test func deepNestingIsRefused() {
        for open in ["[", "{\"a\":"] {
            let error = #expect(throws: JSONSyntaxError.self) { try parse(String(repeating: open, count: 500_000)) }
            #expect(error?.message.contains("levels deep") == true)
        }
    }

    @Test(arguments: [
        (#"\frac{a}{b}"#, "\\frac"), (#"\beta"#, "\\beta"), (#"\nu"#, "\\nu"), (#"\theta"#, "\\theta"), (#"\rho"#, "\\rho"),
        (#"\sigma"#, "\\sigma"), (#"\alpha"#, "\\alpha"), (#"\underline{x}"#, "\\underline"), (#"\{"#, nil), (#"\nBody"#, nil), (#"\u000c"#, nil),
    ])
    func singleBackslashesAreFound(_ text: String, command: String?) throws {
        let damage = try parse("[1, \"a \(text) b\"]").damage
        #expect(damage.count == 1)
        #expect(damage.first?.likelyCommand == command)
        #expect(damage.first?.path == [1])
    }

    @Test func rawControlCharactersAreFound() throws {
        for character in ["\n", "\t", "\u{0}", "\u{1F}", "\u{7F}", "\u{80}", "\u{9F}"] {
            #expect(try parse("\"a\(character)b\"").damage.count == 1)
        }
        #expect(try parse("\"a\u{A0}é\u{2028}\"").damage.isEmpty)
    }
}
