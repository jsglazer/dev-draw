import DevDrawCore
import DevDrawRender
import Foundation

#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

/// What the editor needs from the platform's text view. Positions count UTF-16 units of the displayed text.
@MainActor
protocol LabelEditorView: AnyObject {
    var isComposing: Bool { get }
    var displaySelection: Range<Int> { get set }
    func setTypingAttributes(_ attributes: [NSAttributedString.Key: Any])
}

/// Connects a native text view to a `LabelEditSession`. Both platforms share this class; the text views only forward events to it.
///
/// The view edits its own text first, exactly as any text view would. Then the change is applied to the Markdown source, and the view's text is
/// updated with whatever the source now looks like. So typing, dictation, dead keys and other input methods all take the same path.
@MainActor
final class LabelEditor: NSObject {
    let system: LabelTextSystem
    private(set) var session: LabelEditSession
    private let builder: LabelTextBuilder
    private var isRendering = false
    weak var view: (any LabelEditorView)?
    /// Called after the text or its layout changed.
    var onChange: () -> Void = {}

    init(source: String, variables: LabelVariables = .none, style: LabelStyle, width: CGFloat) throws {
        session = try LabelEditSession(source: source, variables: variables, canTypeset: LabelTextBuilder.canTypeset)
        builder = LabelTextBuilder(style: style)
        system = LabelTextSystem(width: width)
        super.init()
        render()
        system.contentStorage.textStorage?.delegate = self
    }

    var geometry: LabelGeometry { system.geometry() }

    /// The view finished changing its text.
    func viewTextDidChange() {
        guard let view, !isRendering, !view.isComposing, session.hasPendingEdit else { return }
        session.commit(caret: view.displaySelection.upperBound)
        render()
        onChange()
    }

    /// The view's cursor moved, and no mouse drag is in progress.
    func viewSelectionDidChange() {
        guard let view, !isRendering, !view.isComposing, !session.hasPendingEdit else { return }
        let before = session.composed
        session.viewDidSelect(view.displaySelection)
        if session.composed != before || view.displaySelection != session.displaySelection, view.displaySelection.isEmpty {
            render()
            onChange()
        }
    }

    /// Waits for an input method to finish: the next change of the model comes back here.
    func setVariables(_ variables: LabelVariables) {
        guard variables != session.variables, view?.isComposing != true, !session.hasPendingEdit else { return }
        session.setVariables(variables)
        render()
        onChange()
    }

    func undo() { session.undo(); render(); onChange() }
    func redo() { session.redo(); render(); onChange() }

    /// Makes the view show the session's text. Only what differs is replaced, so input methods keep their context.
    private func render() {
        guard let storage = system.contentStorage.textStorage else { return }
        isRendering = true
        defer { isRendering = false }
        let target = builder.attributedString(for: session.composed)
        system.contentStorage.performEditingTransaction { Self.update(storage, to: target) }
        // TextKit can keep the old line spacing of a paragraph that is no longer the first or last. Laying out the whole label again prevents that,
        // and labels are short.
        system.layoutManager.invalidateLayout(for: system.layoutManager.documentRange)
        guard let view else { return }
        if view.displaySelection != session.displaySelection { view.displaySelection = session.displaySelection }
        view.setTypingAttributes(builder.typingAttributes)
    }

    private static func update(_ storage: NSTextStorage, to target: NSAttributedString) {
        let old = Array(storage.string.utf16)
        let new = Array(target.string.utf16)
        if old != new {
            let shorter = min(old.count, new.count)
            var prefix = 0
            while prefix < shorter, old[prefix] == new[prefix] { prefix += 1 }
            var suffix = 0
            while suffix < shorter - prefix, old[old.count - 1 - suffix] == new[new.count - 1 - suffix] { suffix += 1 }
            storage.replaceCharacters(
                in: NSRange(prefix ..< old.count - suffix),
                with: target.attributedSubstring(from: NSRange(prefix ..< new.count - suffix)),
            )
        }
        target.enumerateAttributes(in: NSRange(0 ..< new.count)) { attributes, range, _ in
            var isSame = true
            storage.enumerateAttributes(in: range) { current, _, stop in
                if !NSDictionary(dictionary: current).isEqual(to: attributes) { isSame = false; stop.pointee = true }
            }
            if !isSame { storage.setAttributes(attributes, range: range) }
        }
    }
}

extension LabelEditor: NSTextStorageDelegate {
    #if os(macOS)
        typealias EditActions = NSTextStorageEditActions
    #else
        typealias EditActions = NSTextStorage.EditActions
    #endif

    nonisolated func textStorage(
        _ storage: NSTextStorage, didProcessEditing actions: EditActions, range: NSRange, changeInLength delta: Int,
    ) {
        guard actions.contains(.editedCharacters) else { return }
        let replacement = (storage.string as NSString).substring(with: range)
        MainActor.assumeIsolated {
            guard !isRendering else { return }
            session.viewDidReplace(range.location ..< range.location + range.length - delta, with: replacement)
        }
    }
}

/// What the renderer has to know about the label that `view` is showing.
@MainActor
func editedLabel(_ objectID: DrawingObject.ID?, _ view: LabelTextView?) -> DrawingRenderer.EditedLabel? {
    guard let objectID, let view else { return nil }
    return .init(objectID: objectID, geometry: view.editor.geometry)
}

/// Where the text view for a label goes.
struct LabelSpot {
    let id: DrawingObject.ID
    let label: ObjectLabel
    let width: CGFloat
    /// A turned shape is shown upright while its label is edited.
    let isTurned: Bool
    private let origin: (_ height: CGFloat) -> CGPoint

    init?(_ object: DrawingObject, on page: Page) {
        id = object.id
        label = object.label
        switch object {
        case let .shape(shape):
            width = shape.textWidth
            isTurned = shape.rotation != 0
            origin = { let origin = shape.textOrigin(height: $0); return CGPoint(x: origin.x, y: origin.y) }
        case let .connector(connector):
            guard let route = page.route(of: connector) else { return nil }
            width = DrawingRenderer.connectorLabelWidth
            isTurned = false
            origin = { DrawingRenderer.labelOrigin(height: $0, on: route) }
        }
    }

    func frame(height: CGFloat) -> CGRect { CGRect(origin: origin(height), size: CGSize(width: width, height: height)) }
}

/// Undo while a label is open: first what was typed there, step by step, then the changes to the drawing before that.
///
/// The text view's own undo works on the displayed text, which is rebuilt after every edit, so it is switched off.
@MainActor
final class LabelUndoManager: UndoManager {
    weak var editor: LabelEditor?
    weak var document: UndoManager?

    override init() {
        super.init()
        disableUndoRegistration()
    }

    override var canUndo: Bool { editor?.session.canUndo == true || document?.canUndo == true }
    override var canRedo: Bool { editor?.session.canRedo == true || document?.canRedo == true }
    override func undo() { if editor?.session.canUndo == true { editor?.undo() } else { document?.undo() } }
    override func redo() { if editor?.session.canRedo == true { editor?.redo() } else { document?.redo() } }
}
