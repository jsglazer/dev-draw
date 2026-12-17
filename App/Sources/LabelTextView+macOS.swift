#if os(macOS)
    import AppKit
    import DevDrawRender

    /// The text view that appears inside a shape while its label is edited on the Mac. It always runs on TextKit 2.
    final class LabelTextView: NSTextView {
        let editor: LabelEditor
        private let labelUndoManager = LabelUndoManager()
        /// Takes over once everything typed into this label is undone.
        var documentUndoManager: UndoManager? {
            get { labelUndoManager.document }
            set { labelUndoManager.document = newValue }
        }

        /// Called when the user presses Escape.
        var onFinish: () -> Void = {}

        init(editor: LabelEditor, cursorColor: NSColor) {
            self.editor = editor
            super.init(frame: .zero, textContainer: editor.system.container)
            labelUndoManager.editor = editor
            delegate = self
            // Drawings are always on white paper, whatever the app's appearance is.
            appearance = NSAppearance(named: .aqua)
            insertionPointColor = cursorColor
            drawsBackground = false
            textContainerInset = .zero
            isHorizontallyResizable = false
            isVerticallyResizable = false
            clipsToBounds = false
            allowsUndo = false
            isRichText = true
            importsGraphics = false
            usesFontPanel = false
            usesRuler = false
            usesFindBar = false
            // Anything that rewrites what was typed would break LaTeX.
            isAutomaticQuoteSubstitutionEnabled = false
            isAutomaticDashSubstitutionEnabled = false
            isAutomaticTextReplacementEnabled = false
            isAutomaticSpellingCorrectionEnabled = false
            isAutomaticTextCompletionEnabled = false
            isAutomaticLinkDetectionEnabled = false
            isAutomaticDataDetectionEnabled = false
            isContinuousSpellCheckingEnabled = false
            isGrammarCheckingEnabled = false
            smartInsertDeleteEnabled = false
            inlinePredictionType = .no
            writingToolsBehavior = .none
            editor.view = self
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { nil }

        override var undoManager: UndoManager? { labelUndoManager }
        @objc func undo(_: Any?) { labelUndoManager.undo() }
        @objc func redo(_: Any?) { labelUndoManager.redo() }

        override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
            switch item.action {
            case #selector(undo(_:)): labelUndoManager.canUndo
            case #selector(redo(_:)): labelUndoManager.canRedo
            default: super.validateUserInterfaceItem(item)
            }
        }

        override func cancelOperation(_: Any?) { onFinish() }

        /// Where a single click put the cursor, while the button is down and the pointer has selected nothing. Empty until the first report.
        private var clickStart: [NSValue]?

        /// At some exact positions TextKit selects text when the button comes up, though the pointer never moved. A click must only place the cursor.
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 1, !event.modifierFlags.contains(.shift) { clickStart = [] }
            super.mouseDown(with: event)
            clickStart = nil
        }

        /// A drag reports every step with `stillSelecting`. The text must not change under the pointer, so the editor hears only about the last one.
        override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
            var ranges = ranges
            if let start = clickStart {
                if stillSelecting {
                    // The first step is the cursor where the button went down. A longer selection after it means a real drag.
                    clickStart = ranges.allSatisfy { $0.rangeValue.length == 0 } ? ranges : nil
                } else if !start.isEmpty {
                    ranges = start
                }
            }
            super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
            if !stillSelecting { editor.viewSelectionDidChange() }
        }

        // Copying gives the Markdown and LaTeX source, and only plain text comes in.
        override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
        override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

        override func writeSelection(to pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
            guard type == .string else { return false }
            return pasteboard.setString(editor.session.sourceText(of: displaySelection), forType: .string)
        }

        /// AppKit's own plain-text paste does nothing in this view, so every paste command reads the clipboard's text directly. That goes through the
        /// same editing path as typing.
        override func paste(_: Any?) { pasteText() }
        override func pasteAsPlainText(_: Any?) { pasteText() }
        override func pasteAsRichText(_: Any?) { pasteText() }

        private func pasteText() {
            guard !isComposing, NSPasteboard.general.availableType(from: [.string]) != nil else { return NSSound.beep() }
            _ = readSelection(from: .general, type: .string)
        }
    }

    extension LabelTextView: LabelEditorView {
        var isComposing: Bool { hasMarkedText() }

        var displaySelection: Range<Int> {
            get { Range(selectedRange()) ?? 0 ..< 0 }
            set { setSelectedRange(NSRange(newValue)) }
        }

        /// Writes text at the cursor. Returns false while an input method is in the middle of a word.
        func insert(_ text: String) -> Bool {
            guard !isComposing else { return false }
            insertText(text, replacementRange: selectedRange())
            return true
        }

        func setTypingAttributes(_ attributes: [NSAttributedString.Key: Any]) { typingAttributes = attributes }
    }

    extension LabelTextView: NSTextViewDelegate {
        func textDidChange(_: Notification) { editor.viewTextDidChange() }
    }
#endif
