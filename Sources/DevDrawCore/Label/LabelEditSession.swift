/// The state of one label while it is being edited.
///
/// The text view shows the composed text, in which equations are single characters and most Markdown markers are missing. This type turns what the
/// view reports, in displayed positions, into edits of the Markdown source, and says what the view must show next. It holds no view and no clock.
public struct LabelEditSession: Sendable {
    public typealias CanTypeset = @Sendable (Equation) -> Bool

    private struct Snapshot: Equatable {
        let source: String
        let selection: Range<Int>
    }

    /// Changes the view has made to its own text since `composed` was laid out. Several are kept as one while an input method is composing.
    private struct PendingEdit {
        var replaced: Range<Int>
        var newLength: Int
    }

    private let canTypeset: CanTypeset
    public private(set) var variables: LabelVariables
    private var pending: PendingEdit?
    /// The view's text right now. It differs from `composed` only while an edit is pending.
    private var viewText: [UInt16]
    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    /// Where the next typed character must land to join the current undo step.
    private var typingContinuesAt: Int?

    public private(set) var composed: ComposedLabel
    /// The selection, in source positions.
    public private(set) var selection: Range<Int>

    public var source: String { composed.label.source }
    public var hasPendingEdit: Bool { pending != nil }
    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var displaySelection: Range<Int> { composed.displayRange(of: selection) }

    /// Starts with the label as it looks outside editing. The first cursor position the view reports reveals the source around it.
    public init(source: String, variables: LabelVariables = .none, canTypeset: @escaping CanTypeset) throws(LabelError) {
        let label = try ParsedLabel(source, variables)
        let end = label.units.count
        self.canTypeset = canTypeset
        self.variables = variables
        selection = end ..< end
        composed = ComposedLabel(label, canTypeset: canTypeset)
        viewText = Array(composed.text.utf16)
    }

    // MARK: What the text view reports

    /// The view replaced `range` of its text with `replacement`.
    ///
    /// Text systems may report a wider range than what changed, so characters that are the same on both sides are trimmed off first. Otherwise they
    /// would count as typed, including those that are not in the source.
    public mutating func viewDidReplace(_ reported: Range<Int>, with replacement: String) {
        let reported = reported.clamped(to: 0 ..< viewText.count)
        let new = Array(replacement.utf16)
        let old = viewText[reported]
        let suffix = zip(old.reversed(), new.reversed()).prefix { $0 == $1 }.count
        let prefix = zip(old.dropLast(suffix), new.dropLast(suffix)).prefix { $0 == $1 }.count
        viewText.replaceSubrange(reported, with: new)
        let range = reported.lowerBound + prefix ..< reported.upperBound - suffix
        let newLength = new.count - prefix - suffix
        if range.isEmpty, newLength == 0 { return }

        guard let edit = pending else {
            pending = PendingEdit(replaced: range, newLength: newLength)
            return
        }
        // Widen the pending edit to cover both changes, measured in the text before the first one.
        let currentEnd = edit.replaced.lowerBound + edit.newLength
        let start = min(range.lowerBound, edit.replaced.lowerBound)
        let end = max(range.upperBound, currentEnd)
        pending = PendingEdit(
            replaced: start ..< edit.replaced.upperBound + end - currentEnd,
            newLength: end - start + newLength - range.count,
        )
    }

    /// Applies what the view reported to the source. Call this once the view's text is settled, not while an input method is composing.
    ///
    /// - Parameter caret: the view's cursor after the edit.
    /// - Returns: false if the edit was refused because it would make the label too long.
    @discardableResult
    public mutating func commit(caret: Int) -> Bool {
        guard let edit = pending.map(widened) else { return true }
        pending = nil
        let inserted = (edit.replaced.lowerBound ..< edit.replaced.lowerBound + edit.newLength).clamped(to: 0 ..< viewText.count)
        let replacement = String(decoding: viewText[inserted], as: UTF16.self)
        let beforeCaret = String(decoding: viewText[inserted.lowerBound ..< min(max(caret, inserted.lowerBound), inserted.upperBound)], as: UTF16.self)
        return replace(composed.sourceRange(of: edit.replaced), with: replacement, caretAfter: beforeCaret)
    }

    /// A value of a variable is replaced as a whole. If an edit kept a part of it, that part becomes ordinary text.
    private func widened(_ edit: PendingEdit) -> PendingEdit {
        var edit = edit
        for piece in composed.pieces {
            guard case .variable = piece.content else { continue }
            let start = edit.replaced.lowerBound, end = edit.replaced.upperBound
            guard max(start, piece.display.lowerBound) < min(end, piece.display.upperBound)
                || (start == end && piece.display.lowerBound < start && start < piece.display.upperBound) else { continue }
            let wide = min(start, piece.display.lowerBound) ..< max(end, piece.display.upperBound)
            edit = PendingEdit(replaced: wide, newLength: edit.newLength + wide.count - edit.replaced.count)
        }
        return edit
    }

    /// The view's selection changed without an edit. While text is selected, what is revealed stays as it is, so nothing moves under the pointer.
    public mutating func viewDidSelect(_ display: Range<Int>) {
        guard pending == nil else { return }
        let new = composed.sourceRange(of: display)
        guard new != selection || display.isEmpty else { return }
        if new != selection { typingContinuesAt = nil }
        selection = new
        if selection.isEmpty { recompose(composed.label) }
    }

    /// The source a displayed selection stands for, for copying.
    public func sourceText(of display: Range<Int>) -> String {
        let range = composed.sourceRange(of: display)
        return String(decoding: composed.label.units[range], as: UTF16.self)
    }

    /// The values changed while the label is open, for example because the data was reloaded.
    public mutating func setVariables(_ new: LabelVariables) {
        guard pending == nil, new != variables else { return }
        variables = new
        // Values never change the source, so it is still short enough.
        if let label = try? ParsedLabel(source, new) { recompose(label) }
    }

    // MARK: Undo

    public mutating func undo() { step(from: \.undoStack, to: \.redoStack) }
    public mutating func redo() { step(from: \.redoStack, to: \.undoStack) }

    private mutating func step(from: WritableKeyPath<Self, [Snapshot]>, to: WritableKeyPath<Self, [Snapshot]>) {
        guard let target = self[keyPath: from].last, let label = try? ParsedLabel(target.source, variables) else { return }
        self[keyPath: from].removeLast()
        self[keyPath: to].append(Snapshot(source: source, selection: selection))
        pending = nil
        typingContinuesAt = nil
        selection = target.selection
        recompose(label)
    }

    // MARK: Editing the source

    private mutating func replace(_ range: Range<Int>, with text: String, caretAfter beforeCaret: String) -> Bool {
        let units = composed.label.units
        let inserted = Array(LabelSource.normalized(text).utf16)
        let new = String(decoding: units[..<range.lowerBound] + inserted + units[range.upperBound...], as: UTF16.self)
        guard let label = try? ParsedLabel(new, variables) else {
            recompose(composed.label)
            return false
        }
        if new != source {
            let isTyping = range.isEmpty && inserted.count == 1 && inserted.first.map { !Ascii.isBlank($0) } == true
            if !(isTyping && typingContinuesAt == range.lowerBound) {
                undoStack.append(Snapshot(source: source, selection: selection))
            }
            redoStack = []
            typingContinuesAt = isTyping ? range.lowerBound + 1 : nil
        }
        let caret = min(range.lowerBound + LabelSource.normalized(beforeCaret).utf16.count, label.units.count)
        selection = caret ..< caret
        recompose(label)
        return true
    }

    private mutating func recompose(_ label: ParsedLabel) {
        let reveal = selection.isEmpty ? Reveal(caret: selection.lowerBound, in: label) : composed.reveal
        // A reveal names lines and equations by number, so one from another version of the text means nothing here.
        let isSameText = label.source == composed.label.source && label.variables.count == composed.label.variables.count
        composed = ComposedLabel(label, reveal: selection.isEmpty || isSameText ? reveal : Reveal(caret: selection.upperBound, in: label),
                                 canTypeset: canTypeset)
        viewText = Array(composed.text.utf16)
    }
}
