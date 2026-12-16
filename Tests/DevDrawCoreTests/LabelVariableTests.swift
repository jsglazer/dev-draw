@testable import DevDrawCore
import Testing

struct LabelVariableTests {
    private let values = LabelVariables([DataFixtures.link("m", "d.json", [
        "a": "0.50", "b": "1e-5", "p": "<0.001", "x": "a & \"b\" \\(c\\)", "s": "5% of_x {^}", "md": "**b** _i_ `c` $x$ [l](u)", "v": "$5 \\frac{1}{2} *%*_",
        "lines": "one\n# two", "deep.er": "ok", "empty": "", "dash": "a--b~", "self": "%m.a%", "end": "$", "minus": "-0.30", "dots": "1.2.3", "_i_": "x",
        "x_": "y",
    ])])

    private func shown(_ source: String) throws -> String { try ComposedLabel(ParsedLabel(source, values)) { _ in true }.text }
    private func latex(_ source: String) throws -> String? { try ParsedLabel(source, values).equations.first?.latex }

    @Test("Values are literal text", arguments: [
        ("%m.a%, %m.b%, p %m.p%", "0.50, 1e-5, p <0.001"),
        ("%m.x%", "a & \"b\" \\(c\\)"),
        ("%m.md%", "**b** _i_ `c` $x$ [l](u)"),
        ("%m.v% and $", "$5 \\frac{1}{2} *%*_ and $"),
        ("%m.lines%", "one # two"),
        ("%m.deep.er%", "ok"),
        ("a%m.empty%b", "ab"),
        // A value is not searched for variables again.
        ("%m.self%", "%m.a%"),
        ("n %m.gone%", "n [missing: m.gone]"),
        // Only a name with a linked alias is a variable.
        ("50% of %x.y% and %that% %m% 5%", "50% of %x.y% and %that% %m% 5%"),
        ("5% of %m.a% and %x.y% %m.b%", "5% of 0.50 and %x.y% 1e-5"),
        ("\\%m.a%", "%m.a%"),
        // An underscore in a name does not pair with one in the text.
        ("_b %m.x_%", "_b y"),
        ("`%m.a%`", "0.50"),
        ("- %m.a%\n# %m.b%", "•\t0.50\n1e-5"),
    ])
    func text(source: String, expected: String) throws { #expect(try shown(source) == expected) }

    @Test("Markdown around a value works, and dollar signs in it start no equation", arguments: [
        ("**%m.a%**", RunStyle.bold), ("_%m.md%_", .italic), ("*%m.v%*", .italic), ("`%m.a%`", .code), ("[%m.md%](x)", .link), ("%m.gone%", .missing),
        ("# %m.a%", RunStyle()), ("%m._i_%", RunStyle()),
    ])
    func styles(source: String, style: RunStyle) throws {
        let composed = try ComposedLabel(ParsedLabel(source, values)) { _ in true }
        #expect(composed.pieces.map(\.content) == [.variable(0, style)])
        #expect(composed.label.equations.isEmpty)
    }

    @Test("Values in equations", arguments: [
        ("$\\beta = %m.a%$ %m.p%", "\\beta = {0.50}"),
        ("$%m.b%, p %m.p%$", "\\text{1e-5}, p \\text{<0.001}"),
        ("$%m.minus%$", "{-0.30}"),
        ("$%m.dots%$", "\\text{1.2.3}"),
        ("$%m.s%$", "\\text{5\\% of\\_x \\{{\\char94}\\}}"),
        ("$%m.x%$", "\\text{a \\& {\\char34}b{\\char34} {\\char92}(c{\\char92})}"),
        ("$%m.v%$", "\\text{\\$5 {\\char92}frac\\{1\\}\\{2\\} *\\%*\\_}"),
        ("$x_%m.a%$", "x_{0.50}"),
        ("$$%m.lines%$$", "\\text{one \\# two}"),
        ("$%m.dash%$", "\\text{a-{}-b{\\char126}}"),
        ("$%m.gone%$", "\\textcolor{#C71C1C}{\\text{[missing: m.gone]}}"),
        ("$5\\% + %m.a%$", "5\\% + {0.50}"),
        ("$6% + %m.a%$", "6\\% + {0.50}"),
        ("$%x.y%$", "\\%x.y\\%"),
        ("$%m.end%$", "\\text{\\$}"),
    ])
    func equations(source: String, expected: String) throws { #expect(try latex(source) == expected) }

    @Test func aValueCannotChangeWhereAnEquationEnds() throws {
        let label = try ParsedLabel("$%m.v%$ and %m.end% $y$", values)
        #expect(label.equations.count == 2)
        #expect(label.variables.map(\.key) == ["m.end"])
        #expect(label.variableKeys == ["m.v", "m.end"])
    }

    @Test func withoutLinkedFilesNothingIsAVariable() throws {
        #expect(try ParsedLabel("%m.a% $%m.a%$").variableKeys.isEmpty)
    }

    /// 20,000 characters can name a value thousands of times.
    @Test func repeatingALongValueStaysWithinTheLimitOfALabel() throws {
        let long = LabelVariables([DataFixtures.link("m", "d.json", ["a": String(repeating: "x", count: 5000)])])
        let composed = try ComposedLabel(ParsedLabel(String(repeating: "%m.a% ", count: 3000), long)) { _ in true }
        #expect(composed.length < 100_000)
        #expect(composed.text.contains("[too long: m.a]"))
    }

    // MARK: Positions

    @Test func aValueIsSelectedAsAWhole() throws {
        let composed = try ComposedLabel(ParsedLabel("n %m.a% m", values)) { _ in true }
        #expect(composed.text == "n 0.50 m")
        #expect(composed.sourceRange(of: 3 ..< 5) == 2 ..< 7)
        #expect(composed.sourcePosition(ofCaret: 2) == 2)
        #expect(composed.sourcePosition(ofCaret: 6) == 7)
        #expect(composed.displayPosition(of: 7) == 6)
        #expect(composed.displayRange(of: 0 ..< 9) == 0 ..< 8)
    }

    // MARK: Editing

    @Test func theCursorShowsTheNameAndLeavingHidesIt() throws {
        var session = try LabelEditSession(source: "n %m.a% end", variables: values) { _ in true }
        #expect(session.composed.text == "n 0.50 end")
        session.viewDidSelect(6 ..< 6)
        #expect(session.composed.text == "n %m.a% end")
        #expect(session.displaySelection == 7 ..< 7)
        session.viewDidSelect(11 ..< 11)
        #expect(session.composed.text == "n 0.50 end")
        #expect(session.source == "n %m.a% end")
    }

    @Test func typingAVariableShowsItsValueOnceTheCursorLeaves() throws {
        var session = try LabelEditSession(source: "", variables: values) { _ in true }
        for character in "%m.a% " {
            let end = session.composed.length
            session.viewDidReplace(end ..< end, with: String(character))
            session.commit(caret: end + 1)
        }
        #expect(session.source == "%m.a% ")
        #expect(session.composed.text == "0.50 ")
    }

    @Test func replacingASelectionThatCutsAValueReplacesAllOfIt() throws {
        var session = try LabelEditSession(source: "n %m.a% end", variables: values) { _ in true }
        session.viewDidSelect(0 ..< 4)
        session.viewDidReplace(0 ..< 4, with: "k")
        session.commit(caret: 1)
        // What was left of the value is now ordinary text.
        #expect(session.source == "k50 end")
        session.undo()
        #expect(session.source == "n %m.a% end")
    }

    @Test(arguments: UInt64(1) ... 30)
    func anyEditKeepsTheViewAndTheSourceInStep(seed: UInt64) throws {
        var random = SeededGenerator(state: seed)
        var session = try LabelEditSession(source: "# %m.a%\n- **%m.gone%** $x_%m.p%$ 5%\n%m.md% `%m.b%`", variables: values) { _ in true }
        for _ in 0 ..< 60 {
            let length = session.composed.length
            let start = Int.random(in: 0 ... length, using: &random)
            let range = start ..< min(length, start + Int.random(in: 0 ... 6, using: &random))
            session.viewDidSelect(range)
            let selected = session.displaySelection
            if Bool.random(using: &random) {
                let text = ["%", "m.a", "x", "", "\n", "$", "%m.a%", "*"].randomElement(using: &random) ?? ""
                session.viewDidReplace(selected, with: text)
                session.commit(caret: selected.lowerBound + text.utf16.count)
            }
            let composed = session.composed
            #expect(composed.pieces.reduce(0) { $0 + $1.display.count } == composed.length)
            #expect(zip(composed.pieces, composed.pieces.dropFirst()).allSatisfy { $0.display.upperBound == $1.display.lowerBound })
            #expect(session.displaySelection.upperBound <= composed.length)
            #expect(try composed == ComposedLabel(ParsedLabel(session.source, values), reveal: composed.reveal) { _ in true })
        }
    }
}
