import CoreGraphics
import DevDrawCore
@testable import DevDrawRender
import Foundation
import Testing

@MainActor
struct VariableRenderingTests {
    private func drawing(_ text: String, values: String = ##""n": "0.50", "md": "**b** $x$ 5% \\frac _{}", "wide": "1234567890123456789""##) throws -> Drawing {
        let file = """
        {"format": "devdraw", "version": 1, "data": [{"alias": "m", "path": "a.json", "values": {\(values)}}], "pages": [{"id": "p", "objects": [
        {"id": "a", "type": "rectangle", "x": 20, "y": 20, "width": 200, "height": 60, "text": "\(text)"},
        {"id": "c", "type": "connector", "from": {"point": [20, 150]}, "to": {"point": [220, 150]}, "text": "\(text)"}]}]}
        """
        return try #require(DrawingReader.read(Array(file.utf8)).drawing)
    }

    private func svg(_ drawing: Drawing) throws -> Data { try DrawingExporter.data(for: drawing.pages[0], drawing.variables, as: .svg) }

    private func picture(_ drawing: Drawing, isOutdated: @escaping (String) -> Bool = { _ in false }) throws -> Data {
        let context = try #require(PNGFile.context(width: 260, height: 200))
        let renderer = DrawingRenderer(variables: drawing.variables)
        renderer.isOutdated = isOutdated
        context.translateBy(x: 0, y: 200)
        context.scaleBy(x: 1, y: -1)
        renderer.draw(drawing.pages[0], in: context)
        return try #require(context.makeImage()?.dataProvider?.data) as Data
    }

    /// A value must look as if it had been typed, with everything that has a meaning escaped.
    @Test func aValueLooksLikeTheSameTextTyped() throws {
        #expect(try svg(drawing("a %m.n% b")) == svg(drawing("a 0.50 b")))
        #expect(try svg(drawing("$x_%m.n%$")) == svg(drawing("$x_{0.50}$")))
        let typed = #"\\*\\*b\\*\\* \\$x\\$ 5% \\\\frac \\_{}"#
        #expect(try svg(drawing("%m.md%")) == svg(drawing(typed)))
    }

    @Test func everyCharacterOfAValueIsTypesetInAnEquation() throws {
        let special = #"$%*_\{}^~`'\"&#<>|@-- é 漢 😀"#
        let data = try drawing("$%m.v%$", values: "\"v\": \(JSONValue.string(special).text)")
        let label = try ParsedLabel("$%m.v%$", data.variables)
        #expect(label.equations.allSatisfy(LabelTextBuilder.canTypeset))
        #expect(try svg(data) != svg(drawing("$x$")))
    }

    @Test func aMissingValueIsRedInTextAndInEquations() throws {
        for text in ["%m.none%", "$%m.none%$"] {
            #expect(try String(decoding: svg(drawing(text)), as: UTF8.self).uppercased().contains("#C71C1C"), "\(text)")
        }
        #expect(try !String(decoding: svg(drawing("%m.n%")), as: UTF8.self).uppercased().contains("#C71C1C"))
    }

    @Test func theOutdatedMarkIsOnlyOnScreen() throws {
        let drawing = try drawing("%m.n%")
        #expect(try picture(drawing) != picture(drawing) { $0 == "m.n" })
        #expect(try picture(drawing) == picture(drawing) { $0 == "m.other" })
        // Exports cannot even ask.
        let renderer = DrawingRenderer(variables: drawing.variables)
        renderer.isOutdated = { _ in true }
        let (marked, plain) = (SVGSurface(), SVGSurface())
        renderer.draw(drawing.pages[0].objects, of: drawing.pages[0], on: marked)
        DrawingRenderer(variables: drawing.variables).draw(drawing.pages[0].objects, of: drawing.pages[0], on: plain)
        let area = CGRect(x: 0, y: 0, width: 260, height: 200)
        #expect(marked.document(showing: area, background: nil) == plain.document(showing: area, background: nil))
    }

    @Test func newValuesReplaceTheOldLayout() throws {
        let drawing = try drawing("$%m.n%$")
        let renderer = DrawingRenderer(variables: drawing.variables)
        let before = try #require(renderer.labelSize(of: connector(in: drawing)))
        renderer.variables = try self.drawing("", values: "\"n\": \"1234567\"").variables
        #expect(try #require(renderer.labelSize(of: connector(in: drawing))).width > before.width * 1.5)
    }

    private func connector(in drawing: Drawing) throws -> Connector {
        guard case let .connector(connector) = drawing.object("c") else { throw ExportError.failed }
        return connector
    }
}

private extension JSONValue {
    var text: String { if case let .string(text) = self { String(decoding: (try? JSONEncoder().encode(text)) ?? Data(), as: UTF8.self) } else { "" } }
}
