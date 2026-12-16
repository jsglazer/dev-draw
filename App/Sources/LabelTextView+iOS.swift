#if os(iOS)
    import DevDrawRender
    import UIKit

    /// The text view that appears inside a shape while its label is edited on the iPad. It always runs on TextKit 2.
    final class LabelTextView: UITextView {
        let editor: LabelEditor
        private let labelUndoManager = LabelUndoManager()
        /// Takes over once everything typed into this label is undone.
        var documentUndoManager: UndoManager? {
            get { labelUndoManager.document }
            set { labelUndoManager.document = newValue }
        }

        /// Called when the user presses Escape on a hardware keyboard.
        var onFinish: () -> Void = {}

        init(editor: LabelEditor, cursorColor: UIColor) {
            self.editor = editor
            super.init(frame: .zero, textContainer: editor.system.container)
            labelUndoManager.editor = editor
            delegate = self
            // Drawings are always on white paper, whatever the app's appearance is.
            overrideUserInterfaceStyle = .light
            tintColor = cursorColor
            backgroundColor = .clear
            textContainerInset = .zero
            isScrollEnabled = false
            clipsToBounds = false
            adjustsFontForContentSizeCategory = false
            textDragInteraction?.isEnabled = false
            // Anything that rewrites what was typed would break LaTeX.
            autocorrectionType = .no
            autocapitalizationType = .none
            spellCheckingType = .no
            smartQuotesType = .no
            smartDashesType = .no
            smartInsertDeleteType = .no
            inlinePredictionType = .no
            writingToolsBehavior = .none
            dataDetectorTypes = []
            editor.view = self
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { nil }

        override var undoManager: UndoManager? { labelUndoManager }

        override var keyCommands: [UIKeyCommand]? {
            [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(finish))]
        }

        @objc private func finish() { onFinish() }

        /// Pixels per point of the page. The page is scaled up around this view, so without this the text would be drawn small and then stretched.
        var drawingScale: CGFloat = 2 {
            didSet { if drawingScale != oldValue { updateDrawingScale() } }
        }

        /// UIKit makes a new layer for every paragraph that changes, during layout. So layout has to finish first.
        private func updateDrawingScale() {
            layoutIfNeeded()
            applyDrawingScale(to: layer)
        }

        private func applyDrawingScale(to layer: CALayer) {
            if layer.contentsScale != drawingScale {
                layer.contentsScale = drawingScale
                if layer.contents != nil { layer.setNeedsDisplay() }
            }
            layer.sublayers?.forEach(applyDrawingScale)
        }

        /// Copying gives the Markdown and LaTeX source, and only plain text comes in.
        override func copy(_: Any?) { UIPasteboard.general.string = editor.session.sourceText(of: displaySelection) }

        override func cut(_ sender: Any?) {
            copy(sender)
            deleteBackward()
        }

        override func paste(_: Any?) {
            if let text = UIPasteboard.general.string { insertText(text) }
        }

        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            let formatting = [#selector(toggleBoldface(_:)), #selector(toggleItalics(_:)), #selector(toggleUnderline(_:))]
            return !formatting.contains(action) && super.canPerformAction(action, withSender: sender)
        }
    }

    extension LabelTextView: LabelEditorView {
        var isComposing: Bool { markedTextRange != nil }

        var displaySelection: Range<Int> {
            get { Range(selectedRange) ?? 0 ..< 0 }
            set { selectedRange = NSRange(newValue) }
        }

        /// Writes text at the cursor. Returns false while an input method is in the middle of a word.
        func insert(_ text: String) -> Bool {
            guard !isComposing else { return false }
            insertText(text)
            return true
        }

        func setTypingAttributes(_ attributes: [NSAttributedString.Key: Any]) { typingAttributes = attributes }
    }

    extension LabelTextView: UITextViewDelegate {
        func textViewDidChange(_: UITextView) {
            editor.viewTextDidChange()
            updateDrawingScale()
        }

        func textViewDidChangeSelection(_: UITextView) {
            editor.viewSelectionDidChange()
            // While typing, UIKit moves the cursor before it reports the new text, and that report comes here too.
            if !editor.session.hasPendingEdit { updateDrawingScale() }
        }
    }
#endif
