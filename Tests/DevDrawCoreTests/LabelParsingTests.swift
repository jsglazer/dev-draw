@testable import DevDrawCore
import Testing

/// The displayed text of a label nobody is editing, with `□` for each typeset equation.
func shown(_ source: String, caret: Int? = nil, canTypeset: (Equation) -> Bool = { _ in true }) throws -> String {
    let label = try ParsedLabel(source)
    let reveal = caret.map { Reveal(caret: $0, in: label) } ?? .none
    return ComposedLabel(label, reveal: reveal, canTypeset: canTypeset).text.replacing("\u{FFFC}", with: "□").replacing("\u{200B}", with: "")
}

/// The text that carries a style, joined by `|`.
func styled(_ style: RunStyle, in source: String) throws -> [String] {
    let composed = try ComposedLabel(ParsedLabel(source)) { _ in true }
    let units = Array(composed.text.utf16)
    var found: [String] = []
    var previousEnd = -1
    for piece in composed.pieces {
        guard case let .text(run) = piece.content, run.contains(style) else { continue }
        let text = String(decoding: units[piece.display], as: UTF16.self)
        if piece.display.lowerBound == previousEnd { found[found.count - 1] += text } else { found.append(text) }
        previousEnd = piece.display.upperBound
    }
    return found
}

struct EquationScanningTests {
    @Test("Equations are found with their LaTeX unchanged", arguments: [
        ("$a*b*c$", ["a*b*c"]),
        ("$x_1 + y_1$", ["x_1 + y_1"]),
        ("**$a*b$** and _$x_1$_", ["a*b", "x_1"]),
        ("- $a$\n- **b $c_1$**", ["a", "c_1"]),
        ("$$\\frac{a}{b}$$", ["\\frac{a}{b}"]),
        ("$$\na\n+ b\n$$", ["\na\n+ b\n"]),
        ("$a$$b$", ["a", "b"]),
        ("$\\$5$", ["\\$5"]),
        ("$a\\\\$", ["a\\\\"]),
        ("It costs $100, or $200 with $x$ extras", ["x"]),
        ("from $5 to $10: $x$", ["x"]),
    ])
    func finds(source: String, expected: [String]) throws {
        #expect(try ParsedLabel(source).equations.map(\.latex) == expected)
    }

    @Test("These are not equations", arguments: [
        "$100", "$100 and $200", "$5-$10", "US$ 5 and $ x $", "`$x$`", "``a ` $x$``", "\\$x$", "$x", "$x\ny$", "$$", "$$ $$", "$$x", "a $ b $ c", "$x $",
    ])
    func ignores(source: String) throws {
        #expect(try ParsedLabel(source).equations.isEmpty)
    }

    @Test func codeInsideAnEquationIsNotCode() throws {
        let label = try ParsedLabel("$a`b$ c`")
        #expect(label.equations.map(\.latex) == ["a`b"])
        #expect(try styled(.code, in: "$a`b$ c`").isEmpty)
    }

    @Test func pricesKeepTheirText() throws {
        #expect(try shown("costs $100 or $200") == "costs $100 or $200")
    }

    @Test("A bare percent sign is escaped so it cannot hide the rest", arguments: [
        ("$50% + x$", "50\\% + x"), ("$50\\% + x$", "50\\% + x"), ("$a\\\\%b$", "a\\\\\\%b"),
    ])
    func percent(source: String, latex: String) throws {
        #expect(try ParsedLabel(source).equations.first?.latex == latex)
    }

    @Test func percentOutsideMathIsLeftAlone() throws {
        #expect(try shown("50% of %that%") == "50% of %that%")
    }
}

struct MarkdownTests {
    @Test("Emphasis", arguments: [
        ("**bold**", RunStyle.bold, ["bold"]),
        ("__bold__", .bold, ["bold"]),
        ("*it* and _it_", .italic, ["it", "it"]),
        ("***both***", .bold, ["both"]),
        ("***both***", .italic, ["both"]),
        ("**a *b* c**", .bold, ["a b c"]),
        ("**a *b* c**", .italic, ["b"]),
        ("**bold $x$ more**", .bold, ["bold ", " more"]),
        ("**$x$ a**", .bold, [" a"]),
        ("snake_case_name", .italic, []),
        ("2 * 3 * 4", .italic, []),
        ("\\*not\\*", .italic, []),
        ("*open", .italic, []),
        ("`*x*`", .italic, []),
        ("`*x*`", .code, ["*x*"]),
        ("a ``b ` c`` d", .code, ["b ` c"]),
        ("[text](http://a.b/c_d_e)", .link, ["text"]),
        ("[a **b**](x)", .link, ["a b"]),
        ("[a](x(y)z)", .link, ["a"]),
        ("[a] (x)", .link, []),
        ("[a](x y)", .link, []),
    ])
    func emphasis(source: String, style: RunStyle, expected: [String]) throws {
        #expect(try styled(style, in: source) == expected)
    }

    @Test("Markers are hidden", arguments: [
        ("**bold** *i* `c` [t](u)", "bold i c t"),
        ("# Title\ntext", "Title\ntext"),
        ("####### seven", "####### seven"),
        ("#hash", "#hash"),
        ("\\*a\\* \\$5\\$", "*a* $5$"),
        ("- one\n* two\n+ three", "•\tone\n•\ttwo\n•\tthree"),
        ("- one\n  - two", "•\tone\n•\ttwo"),
        ("1. one\n10) ten", "1.\tone\n10)\tten"),
        ("-dash", "-dash"),
        ("a **b", "a **b"),
        ("a ** b ** c", "a ** b ** c"),
        ("x $a*b*c$ y", "x □ y"),
    ])
    func hidden(source: String, expected: String) throws {
        #expect(try shown(source) == expected)
    }

    @Test func lineKinds() throws {
        let label = try ParsedLabel("# A\n### B\n- a\n  - b\n    - c\n- d\n1. x\n   - y\ntext\n  - z")
        #expect(label.lines.map(\.kind) == [
            .heading(level: 1), .heading(level: 3), .bullet(level: 0), .bullet(level: 1), .bullet(level: 2), .bullet(level: 0),
            .numbered(level: 0, digits: 1), .bullet(level: 1), .body, .bullet(level: 0),
        ])
    }

    @Test("Display equations get their own line", arguments: [
        ("$$x$$", "□"), ("a $$x$$ b", "a\n□\nb"), ("a\n$$\nx\n$$\nb", "a\n□\nb"), ("$$x$$ $$y$$", "□\n□"), ("  $$x$$  ", "□"),
        ("$$x$$ **b**", "□\nb"), ("a $$x$$\n", "a\n□\n"),
    ])
    func display(source: String, expected: String) throws {
        #expect(try shown(source) == expected)
    }

    @Test func anEquationThatDoesNotParseShowsItsSource() throws {
        let label = try ParsedLabel("a $\\frac{$ b")
        let composed = ComposedLabel(label) { _ in false }
        #expect(composed.text == "a $\\frac{$ b")
        #expect(composed.pieces.contains { $0.content == .text([.mathSource, .mathError]) })
    }
}

struct RevealTests {
    private let source = "# Top **b**\nmid **b** $x$ and $y$"

    @Test("Only the cursor's paragraph shows markers, and only the cursor's equation shows LaTeX", arguments: [
        (3, "# Top **b**\nmid b □ and □"),
        (13, "Top b\nmid **b** □ and □"),
        (22, "Top b\nmid **b** $x$ and □"),
        (25, "Top b\nmid **b** $x$ and □"),
        (26, "Top b\nmid **b** □ and □"),
        (31, "Top b\nmid **b** □ and $y$"),
    ])
    func reveals(caret: Int, expected: String) throws {
        #expect(try shown(source, caret: caret) == expected)
    }

    @Test func aRevealedDisplayEquationShowsItsLines() throws {
        #expect(try shown("a\n$$\nx\n$$\nb", caret: 5) == "a\n$$\nx\n$$\nb")
    }

    @Test func bulletsShowTheirMarkerInPlace() throws {
        #expect(try shown("- one\n- two", caret: 2) == "-\tone\n•\ttwo")
    }
}

struct HostileLabelTests {
    @Test func overlongLabelsAreRefused() {
        let limit = LabelLimits.maxLabelLength
        #expect(throws: LabelError.tooLong(length: limit + 1, limit: limit)) { try ParsedLabel(String(repeating: "a", count: limit + 1)) }
        #expect(throws: Never.self) { try ParsedLabel(String(repeating: "a", count: limit)) }
    }

    @Test("Worst-case labels of the maximum length finish quickly", arguments: [
        "*", "_", "*a", "**a ", "a_ ", "*a _b ", "$", "$a ", "$$a", "`", "`a``", "``a`", "[", "[a](", "[a](x", "(", "\\", "\\*", " ", "\n", "- \n", "# ", "$a$",
        "$$a$$ ",
        "[a](()", "\u{1F600}", "`a` ", "**a** ", "$$ ",
    ])
    func linear(unit: String) throws {
        let source = String(String(repeating: unit, count: LabelLimits.maxLabelLength / unit.utf16.count))
        let clock = ContinuousClock()
        let elapsed = try clock.measure {
            for tail in ["", ")", "$", "`"] {
                let label = try ParsedLabel(String(source.dropLast()) + tail)
                let composed = ComposedLabel(label) { _ in true }
                _ = composed.sourceRange(of: 0 ..< composed.length)
            }
        }
        // Generous: this guards against quadratic work (minutes), not against a slow machine.
        #expect(elapsed < .seconds(20))
    }

    @Test func controlCharactersAreCleaned() {
        #expect(LabelSource.normalized("a\tb\r\nc\rd\u{0}e\u{7}\u{FFFC}\u{2028}f") == "a    b\nc\nde\nf")
        #expect(LabelSource.normalized("plain\ntext é 😀") == "plain\ntext é 😀")
    }
}
