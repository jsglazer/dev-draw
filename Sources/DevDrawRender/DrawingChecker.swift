import DevDrawCore
import Foundation

/// Finds everything wrong with a drawing file: what the reader reports, equations that do not parse, and labels that will not look as intended.
public enum DrawingChecker {
    public static func check(_ bytes: [UInt8]) -> [DrawingIssue] {
        let result = DrawingReader.read(bytes)
        var issues = result.issues
        let variables = result.drawing?.variables ?? .none
        for page in result.drawing?.pages ?? [] {
            for object in page.objects {
                let width = switch object {
                case let .shape(shape): CGFloat(shape.textWidth)
                case .connector: DrawingRenderer.connectorLabelWidth
                }
                issues += self.issues(in: object.label, variables, width: width, of: object.id)
                guard case let .shape(shape) = object else { continue }
                for field in shape.fields { issues += self.issues(in: shape.label(for: field), variables, width: DrawingRenderer.fieldWidth, of: object.id) }
            }
        }
        return issues
    }

    public static func passes(_ issues: [DrawingIssue]) -> Bool { issues.allSatisfy { $0.severity == .warning } }

    private static func issues(in label: ObjectLabel, _ variables: LabelVariables, width: CGFloat, of id: String) -> [DrawingIssue] {
        guard !label.text.isEmpty, let layout = try? LabelLayout(source: label.text, variables: variables, style: label.style, width: width) else { return [] }
        let equations = layout.composed.label.equations
        var issues = equations.compactMap { equation in
            LabelTextBuilder.problem(with: equation).map {
                DrawingIssue(.error, objectID: id, "The equation \(shortened(equation.latex)) cannot be typeset. \($0)")
            }
        }
        for box in layout.geometry.overflowingEquations {
            guard let latex = layout.latex(at: box.position) else { continue }
            let widths = "\(Int(box.width.rounded(.up))) pt wide, but there is room for \(Int(width))"
            issues.append(DrawingIssue(.warning, objectID: id, "The equation \(shortened(latex)) is \(widths). Make the shape wider or the text smaller."))
        }
        for key in layout.composed.label.variableKeys.sorted() where variables.value(of: key) == nil {
            issues.append(DrawingIssue(.warning, objectID: id, "The variable %\(key)% has no stored value. Reload the data in the app, or correct the name."))
        }
        guard LabelFonts.isAvailable(label.style.font) else {
            let name = label.style.font.rawValue
            return issues + [DrawingIssue(.warning, objectID: id, "The font \(name) is not on this device, so Inter is shown instead.")]
        }
        let missing = layout.missingCharacters()
        if !missing.isEmpty {
            let list = missing.prefix(10).map { "\"\($0)\"" }.joined(separator: ", ")
            issues.append(DrawingIssue(
                .warning,
                objectID: id,
                "The font \(label.style.font.rawValue) has no \(list). Another font is used, which can differ between devices.",
            ))
        }
        return issues
    }

    private static func shortened(_ latex: String) -> String {
        let line = latex.replacing("\n", with: " ")
        return line.count > 60 ? "$\(line.prefix(57))…$" : "$\(line)$"
    }
}
