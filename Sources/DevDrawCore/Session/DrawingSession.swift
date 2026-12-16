/// An open drawing and the rules for saving it, reloading it and settling conflicts with the version on disk.
///
/// It does no file work itself. `NSDocument` and `UIDocument` report what they find on disk and carry out the saves it asks for. The rules are:
/// - A change on disk is loaded at once if nothing is unsaved, as one undo step. Otherwise the user decides, and nothing is saved until then.
/// - Content that cannot be read never replaces the open drawing.
/// - Nothing on disk is overwritten that the app has not read first, or put aside as a conflict copy.
public struct DrawingSession: Sendable {
    /// Something on disk that differs from what the app last read, and that has not been loaded.
    public enum DiskProblem: Equatable, Sendable {
        /// Someone else changed the file while there were unsaved edits here.
        case conflict
        /// The new content cannot be read.
        case invalid([DrawingIssue])
        /// The file was deleted or moved where the app cannot follow.
        case missing
    }

    public enum DiskState: Equatable, Sendable {
        case contents([UInt8])
        case missing
    }

    /// What became of a look at the disk.
    public enum DiskOutcome: Equatable, Sendable {
        /// The disk holds what the app already has.
        case unchanged
        /// The new version is now the open drawing.
        case loaded
        /// See `problem`.
        case needsAttention
        /// A save overlapped with reading, so the result means nothing. Read again.
        case readAgain
    }

    /// Marks when a read started, to recognise one that a save has overtaken.
    public struct ReadTicket: Equatable, Sendable { fileprivate let saves: Int }

    private enum Unread {
        case drawing(Drawing, [UInt8])
        case invalid([DrawingIssue], [UInt8])
        case missing
    }

    private var history: EditHistory
    /// The exact bytes the app last read from or wrote to the file. Nil before the first save.
    private var diskBytes: [UInt8]?
    private var savedRevision: Int
    private var unread: Unread?
    private var isSaving = false
    private var saves = 0

    /// Problems in the file as it was last loaded that did not keep it from opening.
    public private(set) var issues: [DrawingIssue]

    public var drawing: Drawing { history.drawing }
    public var canUndo: Bool { history.canUndo }
    public var canRedo: Bool { history.canRedo }
    public var hasUnsavedChanges: Bool { history.revision != savedRevision || unread.map(Self.isMissing) == true }

    /// While this is set, autosave must not run.
    public var problem: DiskProblem? {
        switch unread {
        case nil: nil
        case .drawing: .conflict
        case let .invalid(issues, _): .invalid(issues)
        case .missing: .missing
        }
    }

    private static func isMissing(_ unread: Unread) -> Bool { if case .missing = unread { true } else { false } }

    // MARK: Opening

    /// Opens the contents of a file.
    /// - Parameter isNew: the contents are a starting point for a new drawing, not a file to save back to.
    public init(_ bytes: [UInt8], isNew: Bool = false) throws(UnreadableDrawingError) {
        let result = DrawingReader.read(bytes)
        guard let drawing = result.drawing else { throw UnreadableDrawingError(issues: result.issues) }
        history = EditHistory(drawing)
        issues = result.issues
        savedRevision = history.revision
        diskBytes = isNew ? nil : bytes
    }

    // MARK: Editing

    public mutating func perform(_ commands: [EditCommand], mergeKey: String? = nil) throws(EditError) {
        try history.perform(commands, mergeKey: mergeKey)
    }

    public mutating func undo() { history.undo() }
    public mutating func redo() { history.redo() }

    // MARK: Saving

    public enum SaveKind: Sendable {
        /// Back to the drawing's own file.
        case inPlace
        /// To a file the user has just picked, which becomes the drawing's own.
        case toNewFile
    }

    /// Starts a save. Returns nil if the user has to settle a problem first.
    public mutating func beginSave(_ kind: SaveKind) -> SaveRequest? {
        let expected: SaveRequest.Expectation
        switch (kind, unread) {
        case (.toNewFile, _): expected = .anything
        case (.inPlace, .missing): expected = .noFile
        case (.inPlace, nil): expected = diskBytes.map(SaveRequest.Expectation.contents) ?? .noFile
        case (.inPlace, .drawing), (.inPlace, .invalid): return nil
        }
        isSaving = true
        return SaveRequest(bytes: DrawingWriter.write(drawing), expected: expected, revision: history.revision)
    }

    /// Call after every save that was begun, with the error if it failed.
    public mutating func endSave(_ request: SaveRequest, error: (any Error)? = nil) {
        isSaving = false
        saves += 1
        guard let error else {
            diskBytes = request.bytes
            savedRevision = request.revision
            unread = nil
            return
        }
        // The edits are still unsaved, so whatever was found on disk becomes a conflict or a missing file.
        if let changed = error as? DiskChangedError { adopt(changed.found.map(DiskState.contents) ?? .missing, isEditing: true) }
    }

    // MARK: Changes on disk

    public func beginDiskRead() -> ReadTicket { ReadTicket(saves: saves) }

    /// Reports what is on disk now. Harmless to call too often.
    ///
    /// - Parameter isTyping: text is being typed that has not reached the drawing yet, which counts as an unsaved edit.
    public mutating func endDiskRead(_ state: DiskState, ticket: ReadTicket, isTyping: Bool) -> DiskOutcome {
        guard !isSaving, ticket.saves == saves else { return .readAgain }
        return adopt(state, isEditing: isTyping || history.revision != savedRevision)
    }

    @discardableResult
    private mutating func adopt(_ state: DiskState, isEditing: Bool) -> DiskOutcome {
        guard case let .contents(bytes) = state else {
            // A drawing that was never saved has no file to miss.
            guard diskBytes != nil else { return .unchanged }
            unread = .missing
            return .needsAttention
        }
        if bytes == diskBytes {
            unread = nil
            return .unchanged
        }
        let result = DrawingReader.read(bytes)
        guard let new = result.drawing else {
            unread = .invalid(result.issues, bytes)
            return .needsAttention
        }
        if isEditing, new != drawing {
            unread = .drawing(new, bytes)
            return .needsAttention
        }
        load(new, bytes, result.issues)
        return .loaded
    }

    private mutating func load(_ new: Drawing, _ bytes: [UInt8], _ found: [DrawingIssue]) {
        // Loading cannot be refused: the reader has already checked the drawing. It is no step at all if nothing differs.
        try? history.perform([.load(new)])
        issues = found
        diskBytes = bytes
        savedRevision = history.revision
        unread = nil
    }

    /// Loads other contents into the open drawing as one undo step, such as an earlier version from the system's version history.
    /// Unless they are what the file holds, the result still has to be saved.
    public mutating func restore(_ bytes: [UInt8]) throws(UnreadableDrawingError) {
        let result = DrawingReader.read(bytes)
        guard let new = result.drawing else { throw UnreadableDrawingError(issues: result.issues) }
        if case let .drawing(_, found) = unread, found == bytes {
            // Going back to what is on disk settles a conflict in favour of the disk.
            load(new, bytes, result.issues)
            return
        }
        // Loading cannot be refused: the reader has already checked the drawing.
        try? history.perform([.load(new)])
        issues = result.issues
        if bytes == diskBytes { savedRevision = history.revision }
    }

    // MARK: Settling a conflict

    /// Loads the version from disk as one undo step, so undo brings the user's own edits back.
    public mutating func useDiskVersion() {
        guard case let .drawing(new, bytes) = unread else { return }
        load(new, bytes, DrawingReader.read(bytes).issues)
    }

    /// The version on disk, to be put aside before the user's own version replaces it. Nil if there is none.
    /// - Parameter time: such as `2026-12-16 14.03.22`.
    public func conflictCopy(of name: String, time: String) -> ConflictCopy? {
        switch unread {
        case let .drawing(_, bytes), let .invalid(_, bytes): ConflictCopy(name: "\(name) (conflict \(time))", bytes: bytes)
        case .missing, nil: nil
        }
    }

    /// The copy is safely stored, so the next save may replace the version on disk. If that has changed yet again, the save finds out.
    public mutating func didSave(_ copy: ConflictCopy) {
        switch unread {
        case let .drawing(_, bytes), let .invalid(_, bytes):
            guard bytes == copy.bytes else { return }
            diskBytes = bytes
            unread = nil
            // The drawing differs from the file, even if it has not been edited since it was last in step with it.
            savedRevision = -1
        case .missing, nil: return
        }
    }
}

/// A file that cannot be opened, with every reason found.
public struct UnreadableDrawingError: Error, Equatable {
    public let issues: [DrawingIssue]
}
