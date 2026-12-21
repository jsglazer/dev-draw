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
    /// What new objects look like.
    var look: DrawingLook { didSet { if look != oldValue { defaults?.set(look.stored, forKey: "look") } } }
    /// The looks that Copy Format took, for every open drawing, until the app quits.
    var copiedFormat: ObjectFormat?

    var grid: Grid? { usesGrid ? unit.grid : nil }

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        usesGrid = defaults?.object(forKey: "usesGrid") as? Bool ?? true
        snapsToShapes = defaults?.object(forKey: "snapsToShapes") as? Bool ?? true
        mergesShapes = defaults?.object(forKey: "mergesShapes") as? Bool ?? false
        unit = defaults?.string(forKey: "unit").flatMap(MeasureUnit.init) ?? .pixels
        look = defaults?.dictionary(forKey: "look").flatMap(DrawingLook.init(stored:)) ?? .standard
        let size = defaults?.array(forKey: "newPaper") as? [Double] ?? []
        newPaper = size.count == 2 && size.allSatisfy(Paper.sizes.contains) ? Paper(width: size[0], height: size[1]) : nil
    }

    func snapSettings(unit: Double) -> SnapSettings {
        SnapSettings(grid: grid?.step, toShapes: snapsToShapes, distance: 6 * unit)
    }
}

extension DrawingLook {
    /// As the preferences keep it. An empty colour is none.
    var stored: [String: Any] {
        func parts(_ color: RGBA?) -> [Double] { color.map { [$0.red, $0.green, $0.blue, $0.alpha] } ?? [] }
        return ["fill": parts(fill), "line": parts(stroke.color), "text": parts(textColor), "width": stroke.width, "dash": stroke.dash.rawValue]
    }

    /// Nil if something is missing.
    init?(stored: [String: Any]) {
        func color(_ key: String) -> RGBA?? {
            guard let parts = stored[key] as? [Double], parts.isEmpty || parts.count == 4 else { return nil }
            return parts.isEmpty ? .some(nil) : RGBA(red: parts[0], green: parts[1], blue: parts[2], alpha: parts[3])
        }
        guard let fill = color("fill"), let line = color("line"), let text = color("text"), let text, let width = stored["width"] as? Double,
              let dash = (stored["dash"] as? String).flatMap(Dash.init) else { return nil }
        self.init(fill: fill, stroke: Stroke(color: line, width: width, dash: dash), textColor: text)
    }
}
