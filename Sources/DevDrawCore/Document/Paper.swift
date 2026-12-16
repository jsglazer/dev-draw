/// The size of a page, in points. A page without one is an infinite canvas.
public struct Paper: Equatable, Sendable {
    public enum Format: String, CaseIterable, Sendable {
        case letter, legal, ledger

        /// Upright.
        public var paper: Paper {
            switch self {
            case .letter: Paper(width: 612, height: 792)
            case .legal: Paper(width: 612, height: 1008)
            case .ledger: Paper(width: 792, height: 1224)
            }
        }
    }

    /// From a small label to the largest sheet a PDF can have.
    public static let sizes = 10.0 ... 14400.0

    public var width, height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    public var isLandscape: Bool { width > height }
    public var turned: Paper { Paper(width: height, height: width) }
    /// The standard format that this is, upright or not. Nil for any other size.
    public var format: Format? { Format.allCases.first { $0.paper == self || $0.paper.turned == self } }
}
