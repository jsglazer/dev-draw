import CoreGraphics
import Foundation

/// What moving and resizing holds on to. Everything off means free movement.
public struct SnapSettings: Equatable, Sendable {
    /// The distance between grid lines, or nil for no grid.
    public var grid: Double?
    public var toShapes: Bool
    /// How close an edge must come to one of another shape.
    public var distance: Double

    public init(grid: Double?, toShapes: Bool, distance: Double) {
        self.grid = grid
        self.toShapes = toShapes
        self.distance = distance
    }

    public static let off = SnapSettings(grid: nil, toShapes: false, distance: 0)
}

/// A line on screen that shows what something has snapped to.
public struct Guide: Equatable, Sendable {
    public let from, to: DrawingPoint
}

/// Moves positions to the edges and centres of other shapes, or else to the grid. Each axis is settled on its own.
struct Snapper {
    /// One edge or centre line of a shape: a position on one axis and the stretch it covers on the other.
    private struct Line { let position, from, to: Double }

    private let settings: SnapSettings
    private var vertical: [Line] = []
    private var horizontal: [Line] = []

    init(_ page: Page, excluding ids: Set<String>, _ settings: SnapSettings) {
        self.settings = settings
        guard settings.toShapes else { return }
        for case let .shape(shape) in page.objects where !ids.contains(shape.id) {
            let box = shape.bounds
            for x in [box.minX, box.midX, box.maxX] { vertical.append(Line(position: x, from: box.minY, to: box.maxY)) }
            for y in [box.minY, box.midY, box.maxY] { horizontal.append(Line(position: y, from: box.minX, to: box.maxX)) }
        }
    }

    /// How far to shift a rectangle that is being moved, so that an edge or its centre lines up.
    func shift(for box: CGRect) -> (x: Double, y: Double) {
        (shift([box.minX, box.midX, box.maxX], vertical), shift([box.minY, box.midY, box.maxY], horizontal))
    }

    /// Snaps one point, such as a corner that is being dragged.
    func snapped(_ point: DrawingPoint) -> DrawingPoint {
        DrawingPoint(x: point.x + shift([point.x], vertical), y: point.y + shift([point.y], horizontal))
    }

    /// The grid holds on to the first position, which is the left or top edge.
    private func shift(_ positions: [Double], _ lines: [Line]) -> Double {
        let shifts = positions.flatMap { position in lines.map { $0.position - position } }
        if let best = shifts.min(by: { abs($0) < abs($1) }), abs(best) <= settings.distance { return best }
        guard let grid = settings.grid, let first = positions.first else { return 0 }
        return (first / grid).rounded() * grid - first
    }

    /// The lines to show for a rectangle in its final place. An empty one stands for a point.
    func guides(for box: CGRect) -> [Guide] {
        func matches(_ positions: [Double], _ lines: [Line], _ from: Double, _ to: Double) -> [(Double, Double, Double)] {
            var found: [(Double, Double, Double)] = []
            for position in positions {
                let same = lines.filter { abs($0.position - position) < 0.005 }
                guard !same.isEmpty, !found.contains(where: { abs($0.0 - position) < 0.005 }) else { continue }
                found.append((position, same.reduce(from) { min($0, $1.from) }, same.reduce(to) { max($0, $1.to) }))
            }
            return found
        }
        return matches([box.minX, box.midX, box.maxX], vertical, box.minY, box.maxY).map {
            Guide(from: DrawingPoint(x: $0.0, y: $0.1), to: DrawingPoint(x: $0.0, y: $0.2))
        } + matches([box.minY, box.midY, box.maxY], horizontal, box.minX, box.maxX).map {
            Guide(from: DrawingPoint(x: $0.1, y: $0.0), to: DrawingPoint(x: $0.2, y: $0.0))
        }
    }
}
