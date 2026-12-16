import DevDrawCore
import DevDrawRender
import Foundation
import Observation

/// A shape on the milestone 1 proof page. The real document model replaces this in milestone 2.
struct ProofShape: Identifiable, Equatable {
    enum Outline { case rectangle, ellipse, none }

    let id: String
    var frame: CGRect
    var degrees: Double = 0
    var outline = Outline.rectangle
    var fill: RGBA?
    var style = LabelStyle()
    var vertical = VerticalAlignment.middle
    var padding: CGFloat = 10
    var text: String

    var textWidth: CGFloat { frame.width - 2 * padding }

    /// Where text of a given height starts.
    func textOrigin(height: CGFloat) -> CGPoint {
        let y = switch vertical {
        case .top: frame.minY + padding
        case .middle: frame.midY - height / 2
        case .bottom: frame.maxY - padding - height
        }
        return CGPoint(x: frame.minX + padding, y: y)
    }

    func contains(_ point: CGPoint) -> Bool {
        RotatedRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height, degrees: degrees).contains(x: point.x, y: point.y)
    }
}

/// The shapes on the page and which one is being edited. Nothing is saved: files arrive in milestone 2.
@MainActor
@Observable
final class ProofScene {
    static let pageSize = CGSize(width: 1180, height: 820)

    private(set) var shapes = ProofScene.samples
    private(set) var editingID: ProofShape.ID?

    func topShape(at point: CGPoint) -> ProofShape? { shapes.last { $0.contains(point) } }

    func beginEditing(_ id: ProofShape.ID) { editingID = id }
    func endEditing() { editingID = nil }

    func setText(_ text: String, of id: ProofShape.ID) {
        guard let index = shapes.firstIndex(where: { $0.id == id }), shapes[index].text != text else { return }
        shapes[index].text = text
    }

    func reset() {
        editingID = nil
        shapes = Self.samples
    }

    private static let blue = RGBA(red: 0.89, green: 0.94, blue: 1)
    private static let yellow = RGBA(red: 1, green: 0.96, blue: 0.82)
    private static let green = RGBA(red: 0.9, green: 0.97, blue: 0.9)

    private static let samples: [ProofShape] = [
        ProofShape(id: "intro", frame: CGRect(x: 40, y: 30, width: 520, height: 120), outline: .none, style: LabelStyle(size: 15), vertical: .top, text: """
        # Text and math test
        Click or tap a label to edit it. An equation such as $e^{i\\pi} + 1 = 0$ shows its **LaTeX** while the cursor is in it, \
        and the `**` around bold words show only in the paragraph you are in.
        """),
        ProofShape(id: "ols", frame: CGRect(x: 40, y: 170, width: 330, height: 190), fill: blue, text: """
        ## OLS estimator
        For $y = X\\beta + u$ with $\\mathbb{E}[u \\mid X] = 0$, the estimator
        $$\\hat{\\beta} = (X'X)^{-1}X'y$$
        is **unbiased**.
        """),
        ProofShape(id: "list", frame: CGRect(x: 400, y: 170, width: 300, height: 190), fill: yellow, style: LabelStyle(size: 15), text: """
        Steps:
        1. Compute $\\bar{x} = \\frac{1}{n}\\sum_{i=1}^{n} x_i$
        2. Subtract it
          - keep $n - 1$ *degrees of freedom*
          - never divide by $0$
        """),
        ProofShape(id: "ellipse", frame: CGRect(x: 730, y: 170, width: 260, height: 190), outline: .ellipse, fill: green,
                   style: LabelStyle(size: 16, alignment: .center), padding: 40, text: "Centred text with $\\sigma^2$ and\n$$\\int_0^1 f(x)\\,dx$$"),
        ProofShape(id: "rotated", frame: CGRect(x: 60, y: 430, width: 270, height: 90), degrees: -15, fill: yellow,
                   style: LabelStyle(size: 15, alignment: .center),
                   text: "Rotated label with $\\frac{\\partial L}{\\partial \\lambda} = 0$. It turns upright while you edit it."),
        ProofShape(id: "stix", frame: CGRect(x: 400, y: 390, width: 300, height: 120), style: LabelStyle(font: .stixTwoText, size: 18),
                   text: "Serif text in *STIX Two* with $\\sqrt{x^2 + y^2}$ and [a link](https://example.com)."),
        ProofShape(id: "wide", frame: CGRect(x: 780, y: 400, width: 150, height: 90), style: LabelStyle(alignment: .center),
                   text: "Too wide: $a_1 + a_2 + a_3 + a_4 + a_5 + a_6$"),
        ProofShape(id: "bad", frame: CGRect(x: 400, y: 540, width: 300, height: 80), fill: blue,
                   text: "A broken equation, $\\frac{a}{b$, keeps its source. It costs $100, not $200."),
        ProofShape(id: "matrix", frame: CGRect(x: 730, y: 540, width: 330, height: 130), style: LabelStyle(size: 15, alignment: .center),
                   text: "Matrix $\\begin{pmatrix} 1 & \\rho \\\\ \\rho & 1 \\end{pmatrix}$ inline, then\n" +
                       "$$\\left\\{ x \\middle| x^2 \\le \\tfrac{1}{2} \\right\\}$$"),
        ProofShape(id: "empty", frame: CGRect(x: 60, y: 600, width: 270, height: 120), style: LabelStyle(size: 16, alignment: .center), text: ""),
    ]
}
