/// What positions and sizes are shown in. A file always holds points.
public enum MeasureUnit: String, CaseIterable, Sendable {
    case pixels, inches, centimeters, millimeters

    /// A pixel is a point: the size of one pixel on screen at 100%, and in a PNG at 1×.
    public var points: Double {
        switch self {
        case .pixels: 1
        case .inches: 72
        case .centimeters: 72 / 2.54
        case .millimeters: 72 / 25.4
        }
    }

    public var symbol: String {
        switch self {
        case .pixels: "px"
        case .inches: "in"
        case .centimeters: "cm"
        case .millimeters: "mm"
        }
    }

    /// The distance between grid lines, in points, and how many of them there are from one strong line to the next.
    public var grid: Grid {
        switch self {
        case .pixels: Grid(step: 10, strong: 5)
        case .inches: Grid(step: 9, strong: 8)
        case .centimeters, .millimeters: Grid(step: 5 * Self.millimeters.points, strong: 2)
        }
    }
}

public struct Grid: Equatable, Sendable {
    public let step: Double
    public let strong: Int

    public init(step: Double, strong: Int) {
        self.step = step
        self.strong = strong
    }
}
