/// A drawing together with everything needed to undo and redo the changes made to it.
public struct EditHistory: Sendable {
    private struct Step {
        /// The commands that take the drawing to the other side of this step, in the order to apply them.
        let commands: [EditCommand]
        /// The revision on the other side of this step.
        let revision: Int
        let mergeKey: String?
    }

    public private(set) var drawing: Drawing
    /// Identifies a state of the drawing. Undoing back to a state gives its number back, which is how the app knows that nothing is unsaved.
    public private(set) var revision = 0
    private var lastRevision = 0
    private var undoSteps: [Step] = []
    private var redoSteps: [Step] = []

    public var canUndo: Bool { !undoSteps.isEmpty }
    public var canRedo: Bool { !redoSteps.isEmpty }

    public init(_ drawing: Drawing) { self.drawing = drawing }

    /// Carries out commands as one undo step. If one is refused, none of them happens.
    ///
    /// - Parameter mergeKey: consecutive changes to the same objects with the same key become a single step, such as everything typed into a label.
    public mutating func perform(_ commands: [EditCommand], mergeKey: String? = nil) throws(EditError) {
        var new = drawing
        var inverses: [EditCommand] = []
        for command in commands { try inverses.insert(new.apply(command), at: 0) }
        guard new != drawing else { return }
        let before = revision
        redoSteps = []
        drawing = new
        if let mergeKey, let last = undoSteps.last, last.mergeKey == mergeKey,
           let originals = Self.updatedObjects(last.commands), let previous = Self.updatedObjects(inverses), originals.map(\.id) == previous.map(\.id)
        {
            if originals.allSatisfy({ new.object($0.id) == $0 }) {
                // Everything was taken back, so there is nothing left to undo.
                undoSteps.removeLast()
                revision = last.revision
            } else {
                advance()
            }
            return
        }
        undoSteps.append(Step(commands: inverses, revision: before, mergeKey: mergeKey))
        advance()
    }

    /// The objects in a list of commands that only replaces objects, each once. Otherwise nil.
    private static func updatedObjects(_ commands: [EditCommand]) -> [DrawingObject]? {
        let objects = commands.compactMap { if case let .update(object) = $0 { object } else { nil } }
        return objects.count == commands.count && Set(objects.map(\.id)).count == objects.count ? objects : nil
    }

    private mutating func advance() {
        lastRevision += 1
        revision = lastRevision
    }

    public mutating func undo() { step(from: \.undoSteps, to: \.redoSteps) }
    public mutating func redo() { step(from: \.redoSteps, to: \.undoSteps) }

    private mutating func step(from: WritableKeyPath<Self, [Step]>, to: WritableKeyPath<Self, [Step]>) {
        guard let step = self[keyPath: from].last else { return }
        var new = drawing
        var inverses: [EditCommand] = []
        do {
            for command in step.commands { try inverses.insert(new.apply(command), at: 0) }
        } catch {
            // The step was recorded from this very state, so this cannot happen. Leaving the drawing as it is would be the safe outcome.
            assertionFailure("An undo step no longer fits the drawing: \(error)")
            return
        }
        self[keyPath: from].removeLast()
        // A step that was undone and redone is complete: later typing starts a new one.
        self[keyPath: to].append(Step(commands: inverses, revision: revision, mergeKey: nil))
        drawing = new
        revision = step.revision
    }
}
