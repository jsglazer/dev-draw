import DevDrawCore
import Foundation

/// What the canvas needs to know about the drawing.
extension DocumentModel {
    static func newSession(paper: Paper? = CanvasPreferences.shared.newPaper) throws -> DrawingSession {
        let drawing = Drawing.blank
        return try DrawingSession(DrawingWriter.write(drawing.applying([.setPaper(paper, page: drawing.pages[0].id)])), isNew: true)
    }

    func state(unit: Double, reach: Double) -> CanvasState {
        var state = CanvasState(
            drawing: session.drawing, pageID: page.id, selection: selection, tool: tool, snap: preferences.snapSettings(unit: unit), unit: unit, reach: reach,
        )
        state.corners = corners
        state.merges = preferences.mergesShapes
        // A page with one plain layer needs no names.
        state.layer = page.layers.isEmpty ? nil : activeLayer.id
        state.look = preferences.look
        return state
    }

    func object(at point: CGPoint, unit: Double, reach: Double) -> DrawingObject? {
        page.object(at: DrawingPoint(point), tolerance: reach * unit, labelSize: renderer.labelSize)
    }

    static func fileNameTime(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func digits(_ value: Int?) -> String { (value ?? 0)
            .formatted(.number.precision(.integerLength(2...)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
        }
        return [parts.year, parts.month, parts.day].map(digits).joined(separator: "-") + " " + [parts.hour, parts.minute, parts.second].map(digits)
            .joined(separator: ".")
    }
}

/// Connects the system's Undo and Redo commands to the drawing.
@MainActor
final class DocumentUndoManager: UndoManager {
    weak var model: DocumentModel?

    init(model: DocumentModel) {
        self.model = model
        super.init()
        disableUndoRegistration()
    }

    override var canUndo: Bool { model?.canUndo ?? false }
    override var canRedo: Bool { model?.session.canRedo ?? false }
    override func undo() { model?.undo() }
    override func redo() { model?.redo() }
}
