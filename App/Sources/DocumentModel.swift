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
    /// The list of layers goes to a window of its own, or leaves it.
    func layersPlaceDidChange()
    /// Opens the print dialog of the system.
    func printPDF(_ data: Data, _ scale: PrintScale)
}

enum InspectorTab: Hashable { case style, data, library }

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
    private(set) var editingID: DrawingObject.ID?
    /// IDs of the selected objects. A group is always selected as a whole.
    private(set) var selection: Set<DrawingObject.ID> = []
    /// What the drag in progress would do if it ended now.
    private(set) var preview: CanvasDrag.Step?
    var tool = CanvasTool.select {
        didSet {
            if tool != .select { endEditing() }
            if tool != .polygon { finishPolygon() }
        }
    }

    /// The corners of the polygon that is being drawn.
    private(set) var corners: [DrawingPoint] = []
    /// Lets taps add to the selection, for a screen without a Shift key.
    var selectsSeveral = false
    var showsExport = false { didSet { if !showsExport { exportsSelection = false } } }
    /// The export dialog starts with the selection, whatever was exported last.
    var exportsSelection = false
    /// Asks for the name of the layer that the selection moves to.
    var namesNewLayer = false
    /// The picture whose data row is being chosen.
    var linkedPicture: DrawingObject.ID?
    var showsPrint = false
    /// What the print sheet asked for. The print dialog of the system opens once the sheet has closed.
    var printJob: (pdf: Data, scale: PrintScale)?
    /// The dialog for the looks of new objects.
    var showsLook = false
    /// Asks the data panel to open its file picker.
    var wantsDataFile = false
    var layersPlace = LayersPlace.hidden { didSet { if layersPlace != oldValue { host?.layersPlaceDidChange() } } }
    var activeLayerID: String?
    var pickedLayers: Set<String> = []
    /// The commands so far, for the status bar. The last one is the latest.
    private(set) var history = CommandHistory()
    /// The panel beside the page, and which of its two halves is shown.
    var showsInspector = false
    var inspectorTab = InspectorTab.style
    /// What `%alias.name%` in a label stands for.
    private(set) var variables: LabelVariables
    private(set) var message: Message?
    var zoom: CGFloat = 1

    @ObservationIgnored weak var host: (any DocumentHost)?
    /// Whether an input method is in the middle of a word that has not reached the drawing yet.
    @ObservationIgnored var isComposing: () -> Bool = { false }
    /// Writes text at the cursor of the label that is open. Returns false if none is.
    @ObservationIgnored var insertIntoLabel: (String) -> Bool = { _ in false }
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var knownData: [DataLink]
    /// Counts label edits, so that everything typed into a label in one go is one undo step.
    @ObservationIgnored private var labelEdits = 0
    @ObservationIgnored private var drag: CanvasDrag?
    @ObservationIgnored private var lastChange: (name: String, time: Date, number: Int)?
    /// Draws the page and knows how large the labels are.
    @ObservationIgnored let renderer = DrawingRenderer()
    let preferences: CanvasPreferences
    /// Reads the linked data files.
    let data: LinkedData
    /// The middle of the part of the page that is on screen, where pasted text goes.
    @ObservationIgnored var visibleCenter = CGPoint(x: 590, y: 410)
    /// The part of the page that is on screen, or nil if it is not shown.
    @ObservationIgnored var visibleRect: () -> CGRect? = { nil }

    init(
        session: DrawingSession, preferences: CanvasPreferences = .shared, access: DataAccess = .shared, now: @escaping () -> Date = Date.init,
    ) {
        self.session = session
        self.preferences = preferences
        self.now = now
        data = LinkedData(access: access)
        knownData = session.drawing.data
        variables = session.drawing.variables
        renderer.variables = variables
        data.model = self
        renderer.isOutdated = { [weak data] in data?.isOutdated($0) ?? false }
    }

    static func newSession(paper: Paper? = CanvasPreferences.shared.newPaper) throws -> DrawingSession {
        let drawing = Drawing.blank
        return try DrawingSession(DrawingWriter.write(drawing.applying([.setPaper(paper, page: drawing.pages[0].id)])), isNew: true)
    }

    /// Only the first page is shown until milestone 6 adds pages.
    var page: Page { session.drawing.pages[0] }
    var pageCount: Int { session.drawing.pages.count }
    /// The page with the drag in progress.
    var shownPage: Page { preview.map { session.drawing.applying($0.commands).page(page.id) } ?? page }

    func shape(_ id: DrawingShape.ID) -> DrawingShape? { session.drawing.shape(id) }

    // MARK: Changing the drawing

    /// Carries out commands as one undo step.
    /// - Parameter name: changes with the same name that follow each other quickly become one step, such as while dragging in a colour picker.
    func perform(_ commands: [EditCommand], name: String? = nil) {
        guard !commands.isEmpty else { return }
        var key: String?
        if let name {
            note("Change \(name)")
            let time = now(), last = lastChange
            let continues = last?.name == name && time.timeIntervalSince(last?.time ?? .distantPast) < 1
            let number = (last?.number ?? 0) + (continues ? 0 : 1)
            lastChange = (name, time, number)
            key = "\(name) \(number)"
        }
        // Refused only if something would end up outside the limits of the file format. Then nothing happens.
        try? session.perform(commands, mergeKey: key)
        sessionChanged()
    }

    var lastCommand: String { history.entries.last?.text ?? "" }

    /// Shows a command in the status bar.
    func note(_ command: String) { if command != lastCommand { history.add(command) } }

    /// Call after every change of the session.
    private func sessionChanged() {
        // A drag works on the page as it was. If that has changed, its result would overwrite the change.
        cancelDrag()
        if session.drawing.data != knownData {
            knownData = session.drawing.data
            variables = session.drawing.variables
            renderer.variables = variables
        }
        // Nothing on a hidden or locked layer stays selected.
        let existing = selection.intersection(page.editable.map(\.id))
        if existing != selection { selection = existing }
        host?.sessionDidChange()
    }

    func select(_ ids: Set<DrawingObject.ID>) { if ids != selection { selection = ids } }

    /// While a polygon is drawn, undo takes back its last corner.
    var canUndo: Bool { !corners.isEmpty || session.canUndo }

    func undo() {
        if !corners.isEmpty {
            corners.removeLast()
            cancelDrag()
            note("Undo")
            return
        }
        endEditing()
        session.undo()
        sessionChanged()
        note("Undo")
    }

    func redo() {
        endEditing()
        session.redo()
        sessionChanged()
        note("Redo")
    }

    // MARK: Labels

    func beginEditing(_ id: DrawingObject.ID) {
        labelEdits += 1
        editingID = id
        select(page.expanded([id]))
    }

    func endEditing() {
        guard let id = editingID else { return }
        editingID = nil
        // A text box without text cannot be seen, so nobody could delete it.
        if let shape = shape(id), shape.kind == .text, shape.label.text.isEmpty, shape.fill == nil, shape.stroke.color == nil { perform(page.removing([id])) }
    }

    /// - Parameter height: what the text needs now. A text box that is too low for it grows.
    func setText(_ text: String, height: Double, of id: DrawingObject.ID) {
        guard var object = session.drawing.object(id), object.label.text != text else { return }
        object.label.text = text
        if case var .shape(shape) = object, shape.kind == .text, shape.verticalAlignment == .top {
            shape.height = max(shape.height, (height + 2 * shape.padding).rounded(.up))
            object = .shape(shape)
        }
        // The label editor has already applied the length limit, which is all that could be refused here.
        try? session.perform([.update(object)], mergeKey: "label \(labelEdits)")
        sessionChanged()
        note("Edit Text")
    }

    // MARK: Pointer

    /// - Parameters:
    ///   - unit: the size of one point of the screen on the page.
    ///   - reach: how far beside a line or handle still counts, in points of the screen.
    /// - Returns: what was taken hold of.
    @discardableResult
    func press(at point: CGPoint, unit: Double, reach: Double, modifiers: CanvasDrag.Modifiers = []) -> CanvasDrag {
        let drag = CanvasDrag(state(unit: unit, reach: reach), at: DrawingPoint(point), modifiers: modifiers, labelSize: renderer.labelSize)
        self.drag = drag
        if drag.isBlocked { _ = explainBlockedLayer() }
        return drag
    }

    private func state(unit: Double, reach: Double) -> CanvasState {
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

    /// The pointer moves without a button, which shows where the next corner of a polygon would go.
    func hover(at point: CGPoint, unit: Double, reach: Double, modifiers: CanvasDrag.Modifiers = []) {
        guard tool == .polygon, drag == nil else { return }
        let step = CanvasDrag(state(unit: unit, reach: reach), at: DrawingPoint(point), modifiers: modifiers).hover(modifiers: modifiers)
        if step != preview { preview = step }
    }

    /// Ends the polygon as an open line where it is. A single corner is dropped.
    func finishPolygon() {
        guard !corners.isEmpty else {
            if drag == nil { cancelDrag() }
            return
        }
        var state = state(unit: 1, reach: 6)
        state.tool = .polygon
        corners = []
        cancelDrag()
        guard let step = CanvasDrag.finishing(state) else { return }
        perform(step.commands)
        note("Draw Polygon")
        select(step.selection)
        tool = .select
    }

    func dropPolygon() {
        corners = []
        cancelDrag()
    }

    func move(to point: CGPoint, modifiers: CanvasDrag.Modifiers = []) {
        guard let step = drag?.move(to: DrawingPoint(point), modifiers: modifiers) else { return }
        if step != preview { preview = step }
    }

    /// Ends the drag and carries it out.
    /// - Returns: the new text box, whose label should be opened at once.
    @discardableResult
    func release(at point: CGPoint, modifiers: CanvasDrag.Modifiers = []) -> DrawingObject.ID? {
        guard let step = drag?.end(at: DrawingPoint(point), modifiers: modifiers) else { return nil }
        let name = tool == .select || tool == .nodes ? drag?.name : AppCommand.tool(tool).entry.map { "Draw \($0.title)" }
        cancelDrag()
        corners = step.corners
        perform(step.commands)
        if !step.commands.isEmpty, let name { note(name) }
        select(step.selection.intersection(page.editable.map(\.id)))
        guard let created = step.created, session.drawing.object(created) != nil else { return nil }
        // The next press selects again, as in other drawing apps.
        tool = .select
        return shape(created)?.kind == .text ? created : nil
    }

    func cancelDrag() {
        drag = nil
        if preview != nil { preview = nil }
    }

    func object(at point: CGPoint, unit: Double, reach: Double) -> DrawingObject? {
        page.object(at: DrawingPoint(point), tolerance: reach * unit, labelSize: renderer.labelSize)
    }

    // MARK: Saving and reloading

    func beginSave(_ kind: DrawingSession.SaveKind) -> SaveRequest? { session.beginSave(kind) }

    /// The document class updates its "unsaved changes" mark itself once the whole save is over.
    func endSave(_ request: SaveRequest, error: (any Error)? = nil) { session.endSave(request, error: error) }

    func endDiskRead(_ state: DrawingSession.DiskState, ticket: DrawingSession.ReadTicket) -> DrawingSession.DiskOutcome {
        let outcome = keepingEditorIfUnchanged { $0.endDiskRead(state, ticket: ticket, isTyping: isComposing()) }
        if outcome == .loaded { sessionChanged() } else { host?.sessionDidChange() }
        return outcome
    }

    /// Loads an earlier version that the user picked or went back to.
    func restore(_ bytes: [UInt8]) throws {
        endEditing()
        try session.restore(bytes)
        sessionChanged()
    }

    func useDiskVersion() {
        endEditing()
        message = nil
        session.useDiskVersion()
        sessionChanged()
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
        let before = editingID.flatMap(session.drawing.object)
        let result = change(&session)
        if let editingID, session.drawing.object(editingID) != before || !page.editable.contains(where: { $0.id == editingID }) {
            endEditing()
        }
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

    override var canUndo: Bool { model?.canUndo ?? false }
    override var canRedo: Bool { model?.session.canRedo ?? false }
    override func undo() { model?.undo() }
    override func redo() { model?.redo() }
}
