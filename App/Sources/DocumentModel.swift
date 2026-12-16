import DevDrawCore
import DevDrawRender
import Foundation
import Observation

/// What the model needs from the document class of the platform.
@MainActor
protocol DocumentHost: AnyObject {
    /// The file's name without its extension.
    var drawingName: String { get }
    /// The drawing's file, or nil before the first save.
    var drawingURL: URL? { get }
    /// The session changed, so the platform's "unsaved changes" mark may be out of date.
    func sessionDidChange()
    /// Saves to the drawing's own file now, even where autosave is paused.
    func saveNow()
}

/// An open drawing as the views see it. All rules about saving and conflicts are in `DrawingSession`; this only connects them to the screen.
@MainActor
@Observable
final class DocumentModel {
    enum Message: Equatable {
        /// The other version of a conflict was put aside here.
        case copySaved(URL)
        case copyFailed(String)
    }

    private(set) var session: DrawingSession
    private(set) var editingID: DrawingShape.ID?
    private(set) var message: Message?
    var zoom: CGFloat = 1

    @ObservationIgnored weak var host: (any DocumentHost)?
    /// Whether an input method is in the middle of a word that has not reached the drawing yet.
    @ObservationIgnored var isComposing: () -> Bool = { false }
    @ObservationIgnored private let now: () -> Date
    /// Counts label edits, so that everything typed into a label in one go is one undo step.
    @ObservationIgnored private var labelEdits = 0

    init(session: DrawingSession, now: @escaping () -> Date = Date.init) {
        self.session = session
        self.now = now
    }

    /// A new drawing. Until milestone 3 adds drawing tools it starts with the sample labels, because an empty one could not be used.
    static func newSession() throws -> DrawingSession {
        guard let url = Bundle.main.url(forResource: "sample", withExtension: "devdraw") else { throw CocoaError(.fileNoSuchFile) }
        return try DrawingSession(Array(Data(contentsOf: url)), isNew: true)
    }

    /// Only the first page is shown until milestone 6 adds pages.
    var page: Page { session.drawing.pages[0] }
    var pageCount: Int { session.drawing.pages.count }

    func shape(_ id: DrawingShape.ID) -> DrawingShape? { session.drawing.shape(id) }

    func topShape(at point: CGPoint) -> DrawingShape? {
        for case let .shape(shape) in page.objects.reversed() where shape.frame.contains(x: point.x, y: point.y) { return shape }
        return nil
    }

    // MARK: Editing

    func beginEditing(_ id: DrawingShape.ID) {
        labelEdits += 1
        editingID = id
    }

    func endEditing() { editingID = nil }

    func setText(_ text: String, of id: DrawingShape.ID) {
        guard var shape = shape(id), shape.label.text != text else { return }
        shape.label.text = text
        // The label editor has already applied the length limit, which is all that could be refused here.
        try? session.perform([.update(.shape(shape))], mergeKey: "label \(labelEdits)")
        host?.sessionDidChange()
    }

    func undo() {
        endEditing()
        session.undo()
        host?.sessionDidChange()
    }

    func redo() {
        endEditing()
        session.redo()
        host?.sessionDidChange()
    }

    // MARK: Saving and reloading

    func beginSave(_ kind: DrawingSession.SaveKind) -> SaveRequest? { session.beginSave(kind) }

    /// The document class updates its "unsaved changes" mark itself once the whole save is over.
    func endSave(_ request: SaveRequest, error: (any Error)? = nil) { session.endSave(request, error: error) }

    func endDiskRead(_ state: DrawingSession.DiskState, ticket: DrawingSession.ReadTicket) -> DrawingSession.DiskOutcome {
        let outcome = keepingEditorIfUnchanged { $0.endDiskRead(state, ticket: ticket, isTyping: isComposing()) }
        host?.sessionDidChange()
        return outcome
    }

    /// Loads an earlier version that the user picked or went back to.
    func restore(_ bytes: [UInt8]) throws {
        endEditing()
        try session.restore(bytes)
        host?.sessionDidChange()
    }

    func useDiskVersion() {
        endEditing()
        message = nil
        session.useDiskVersion()
        host?.sessionDidChange()
    }

    /// Puts the version on disk aside, then saves the user's own. Without a copy nothing is overwritten.
    func keepMine() {
        guard let host, let copy = session.conflictCopy(of: host.drawingName, time: Self.fileNameTime(now())) else { return }
        do {
            let beside = host.drawingURL.map { DiskFolder(url: $0.deletingLastPathComponent()) }
            let url = try copy.save(in: [beside, DiskFolder(url: .documentsDirectory)].compactMap(\.self))
            session.didSave(copy)
            message = .copySaved(url)
            host.sessionDidChange()
            host.saveNow()
        } catch {
            message = .copyFailed(error.localizedDescription)
        }
    }

    func dismissMessage() { message = nil }

    /// A label stays open when someone else changes another part of the drawing. It closes if its own shape changed.
    private func keepingEditorIfUnchanged<Result>(_ change: (inout DrawingSession) -> Result) -> Result {
        let before = editingID.flatMap(shape)
        let result = change(&session)
        if let editingID, shape(editingID) != before { endEditing() }
        return result
    }

    private static func fileNameTime(_ date: Date) -> String {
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

    override var canUndo: Bool { model?.session.canUndo ?? false }
    override var canRedo: Bool { model?.session.canRedo ?? false }
    override func undo() { model?.undo() }
    override func redo() { model?.redo() }
}
