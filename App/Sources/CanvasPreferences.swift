import DevDrawCore
import Foundation
import Observation

/// How the canvas helps with placing things. These belong to the device, not to a drawing.
@MainActor
@Observable
final class CanvasPreferences {
    static let shared = CanvasPreferences(defaults: .standard)

    /// Nil forgets everything when the app quits, for tests.
    @ObservationIgnored private let defaults: UserDefaults?

    /// Shows the grid and snaps to it.
    var usesGrid: Bool { didSet { defaults?.set(usesGrid, forKey: "usesGrid") } }
    var snapsToShapes: Bool { didSet { defaults?.set(snapsToShapes, forKey: "snapsToShapes") } }
    /// A new shape that starts on a corner of another one becomes part of it.
    var mergesShapes: Bool { didSet { defaults?.set(mergesShapes, forKey: "mergesShapes") } }
    /// What positions and sizes are shown in. The grid follows it.
    var unit: MeasureUnit { didSet { defaults?.set(unit.rawValue, forKey: "unit") } }
    /// What a new drawing starts with. Nil for an infinite canvas.
    var newPaper: Paper? { didSet { defaults?.set(newPaper.map { [$0.width, $0.height] }, forKey: "newPaper") } }
    /// The looks that Copy Format took, for every open drawing, until the app quits.
    var copiedFormat: ObjectFormat?

    var grid: Grid? { usesGrid ? unit.grid : nil }

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        usesGrid = defaults?.object(forKey: "usesGrid") as? Bool ?? true
        snapsToShapes = defaults?.object(forKey: "snapsToShapes") as? Bool ?? true
        mergesShapes = defaults?.object(forKey: "mergesShapes") as? Bool ?? false
        unit = defaults?.string(forKey: "unit").flatMap(MeasureUnit.init) ?? .pixels
        let size = defaults?.array(forKey: "newPaper") as? [Double] ?? []
        newPaper = size.count == 2 && size.allSatisfy(Paper.sizes.contains) ? Paper(width: size[0], height: size[1]) : nil
    }

    func snapSettings(unit: Double) -> SnapSettings {
        SnapSettings(grid: grid?.step, toShapes: snapsToShapes, distance: 6 * unit)
    }
}
