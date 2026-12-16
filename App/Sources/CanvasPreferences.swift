import DevDrawCore
import Foundation
import Observation

/// How the canvas helps with placing things. These belong to the device, not to a drawing.
@MainActor
@Observable
final class CanvasPreferences {
    static let shared = CanvasPreferences(defaults: .standard)
    static let gridStep = 10.0

    /// Nil forgets everything when the app quits, for tests.
    @ObservationIgnored private let defaults: UserDefaults?

    /// Shows the grid and snaps to it.
    var usesGrid: Bool { didSet { defaults?.set(usesGrid, forKey: "usesGrid") } }
    var snapsToShapes: Bool { didSet { defaults?.set(snapsToShapes, forKey: "snapsToShapes") } }

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        usesGrid = defaults?.object(forKey: "usesGrid") as? Bool ?? true
        snapsToShapes = defaults?.object(forKey: "snapsToShapes") as? Bool ?? true
    }

    func snapSettings(unit: Double) -> SnapSettings {
        SnapSettings(grid: usesGrid ? Self.gridStep : nil, toShapes: snapsToShapes, distance: 6 * unit)
    }
}
