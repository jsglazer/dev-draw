import CoreGraphics
@testable import DevDrawMath
import Testing

private let black = MathColor(red: 0, green: 0, blue: 0, alpha: 1)

private func times(_ text: String, _ count: Int) -> String { String(repeating: text, count: count) }

private let hostileEquations: [String] = {
    var all: [String] = []
    all.append("\\def\\a{\\a\\a}\\a")
    all.append("\\def\\a{x\\a}\\a")
    all
        .append(
            // swiftlint:disable:next line_length
            "\\def\\a{xxxxxxxxxx}\\def\\b{\\a\\a\\a\\a\\a\\a\\a\\a\\a\\a}\\def\\c{\\b\\b\\b\\b\\b\\b\\b\\b\\b\\b}\\def\\d{\\c\\c\\c\\c\\c\\c\\c\\c\\c\\c}\\def\\e{\\d\\d\\d\\d\\d\\d\\d\\d\\d\\d}\\e\\e\\e\\e",
        )
    all.append(times("{", 4000) + "x" + times("}", 3999))
    all.append(times("\\frac{", 600) + "x" + times("}{y}", 600))
    all.append(times("\\sqrt", 1500) + " x")
    all.append(times("x^{", 1900) + "y" + times("}", 1900))
    all.append(times("\\left(", 500) + "x" + times("\\right)", 500))
    all.append("\\rule{99999999999em}{1em}")
    all.append("\\kern{-99999999999em} x")
    all.append("\\rule{1e400em}{1em}")
    all.append(times("x", 8001))
    all.append("\\def\\a{" + times("x", 3900) + "}" + times("\\a", 999))
    all.append("\\def\\a{" + times("x", 490) + "}" + times("\\a", 245))
    return all
}()

struct MathTypesetterTests {
    @Test("Everyday equations typeset", arguments: [
        "x^2", "\\frac{a}{b}", "\\hat{\\beta}_1 = (X'X)^{-1}X'y", "\\left\\{ x \\middle| y \\right\\}", "\\begin{pmatrix} a & b \\\\ c & d \\end{pmatrix}",
        "\\begin{aligned} a &= b \\\\ c &= d \\end{aligned}", "\\sum_{i=1}^n \\mathbb{E}[y_i]", "\\text{if } x \\ge 0", "50\\% + x", "\n a \n + b \n",
    ])
    func typesets(latex: String) throws {
        for isDisplay in [true, false] {
            let layout = try MathTypesetter.layout(latex, isDisplay: isDisplay, color: black)
            #expect(layout.width > 0)
            #expect(layout.height + layout.depth > 0)
        }
    }

    @Test func displayStyleIsTaller() throws {
        let inline = try MathTypesetter.layout("\\sum_{i=1}^n x", isDisplay: false, color: black)
        let display = try MathTypesetter.layout("\\sum_{i=1}^n x", isDisplay: true, color: black)
        #expect(display.height > inline.height)
    }

    @Test(
        "Equations that do not parse are errors with a reason",
        arguments: ["\\frac{a", "\\nosuchcommand", "a}", "\\left( a", "x^2^3", "\\begin{foo}\\end{foo}"],
    )
    func rejects(latex: String) {
        do {
            _ = try MathTypesetter.layout(latex, isDisplay: false, color: black)
            Issue.record("\(latex) was accepted")
        } catch {
            #expect(!error.message.isEmpty)
        }
    }

    @Test("Hostile equations end quickly, as an error or a finite layout", arguments: hostileEquations)
    func hostile(latex: String) {
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            if let layout = try? MathTypesetter.layout(latex, isDisplay: true, color: black) {
                #expect(layout.width.isFinite && layout.width <= MathTypesetter.maxExtent)
                #expect((layout.height + layout.depth).isFinite)
            }
        }
        #expect(elapsed < .seconds(10))
    }
}
