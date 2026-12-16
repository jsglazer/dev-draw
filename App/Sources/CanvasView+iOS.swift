#if os(iOS)
    import DevDrawCore
    import DevDrawRender
    import SwiftUI
    import UIKit

    /// The page on iPad and iPhone.
    ///
    /// The drawing view is as large as the window and redraws with the current pan and zoom, so it stays sharp without a huge backing store. The scroll
    /// view above it is transparent: it handles the gestures and carries the text view, which it scales along with the page.
    final class CanvasView: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        fileprivate let model: DocumentModel
        private let drawing: DrawingView
        private let scroll = UIScrollView()
        private let content = UIView()
        private(set) var textView: LabelTextView?
        private var fittedWidth: CGFloat = 0
        /// The page follows the width of the window until the user picks a zoom.
        private var followsWidth = true
        /// The zoom that the model had last.
        private var modelZoom: CGFloat = 1
        var onZoom: (CGFloat) -> Void = { _ in }
        var accent = UIColor.tintColor

        /// iPhone is for viewing only.
        private let canEdit = UIDevice.current.userInterfaceIdiom == .pad

        init(model: DocumentModel) {
            self.model = model
            drawing = DrawingView(model: model)
            super.init(frame: .zero)
            scroll.delegate = self
            scroll.minimumZoomScale = ZoomRange.minimum
            scroll.maximumZoomScale = ZoomRange.maximum
            scroll.contentInsetAdjustmentBehavior = .never
            scroll.alwaysBounceVertical = true
            scroll.alwaysBounceHorizontal = true
            scroll.addSubview(content)
            addSubview(drawing)
            addSubview(scroll)
            model.isComposing = { [weak self] in self?.textView?.isComposing == true }
            fitToPage()
            if canEdit { addGestures() }
            NotificationCenter.default.addObserver(
                self, selector: #selector(keyboardWillChange), name: UIResponder.keyboardWillChangeFrameNotification, object: nil,
            )
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { nil }

        override var undoManager: UndoManager? { (model.host as? UIDocument)?.undoManager }

        /// Makes the content as large as the page. Its own coordinates are those of the page, which may start left of or above zero.
        private func fitToPage() {
            let area = model.page.area
            let bounds = CGRect(x: area.x, y: area.y, width: area.width, height: area.height)
            guard bounds != content.bounds else { return }
            let zoom = scroll.zoomScale
            let shift = CGPoint(x: (content.bounds.minX - bounds.minX) * zoom, y: (content.bounds.minY - bounds.minY) * zoom)
            content.bounds = bounds
            content.frame.origin = .zero
            scroll.contentSize = CGSize(width: bounds.width * zoom, height: bounds.height * zoom)
            // The sheet can grow to the left or upwards. What is on screen stays where it is.
            if fittedWidth > 0 { scroll.contentOffset = CGPoint(x: scroll.contentOffset.x + shift.x, y: scroll.contentOffset.y + shift.y) }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            drawing.frame = bounds
            scroll.frame = bounds
            if followsWidth, bounds.width > 0, bounds.width != fittedWidth {
                fittedWidth = bounds.width
                scroll.zoomScale = min(1.5, max(ZoomRange.minimum, bounds.width / content.bounds.width))
                settleZoom()
            }
            centerContent()
            updateDrawing()
        }

        // MARK: Touch

        /// Where the touch that may become a drag began, and whether it was the pencil.
        private var touchStart = (point: CGPoint.zero, isPencil: false)
        /// The size of one point of the screen on the page.
        private var unit: CGFloat { 1 / scroll.zoomScale }
        /// How far beside a line or handle still counts. A pencil is as precise as a mouse.
        private var reach: Double { touchStart.isPencil ? 8 : 18 }
        private var modifiers: CanvasDrag.Modifiers { model.selectsSeveral ? .constrain : [] }

        private func addGestures() {
            let tap = UITapGestureRecognizer(target: self, action: #selector(didTap))
            let drag = UIPanGestureRecognizer(target: self, action: #selector(didDrag))
            drag.maximumNumberOfTouches = 1
            for gesture in [tap, drag] {
                gesture.delegate = self
                content.addGestureRecognizer(gesture)
            }
            // One finger scrolls only where there is nothing to drag. Two always scroll.
            scroll.panGestureRecognizer.require(toFail: drag)
        }

        func gestureRecognizer(_: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            touchStart = (touch.location(in: content), touch.type == .pencil)
            return true
        }

        override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer, pan !== scroll.panGestureRecognizer else { return true }
            if textView?.frame.contains(touchStart.point) == true { return false }
            endEditing()
            return canvasDragBegins(at: touchStart.point)
        }

        /// Takes hold of what is at a point. Returns false if the touch should scroll instead.
        func canvasDragBegins(at point: CGPoint) -> Bool {
            let drag = model.press(at: point, unit: unit, reach: reach, modifiers: modifiers)
            // A finger has to select something before it can drag it, so that scrolling never moves a shape by accident.
            let begins = drag.holdsSelection || touchStart.isPencil || model.selectsSeveral
            if !begins { model.cancelDrag() }
            return begins
        }

        @objc private func didDrag(_ pan: UIPanGestureRecognizer) {
            // Shift adds to the selection while a drag is prepared, but would hold a movement to one direction.
            let modifiers: CanvasDrag.Modifiers = pan.modifierFlags.contains(.shift) ? .constrain : pan.modifierFlags.contains(.command) ? .free : []
            let point = pan.location(in: content)
            switch pan.state {
            case .changed: model.move(to: point, modifiers: modifiers)
            case .ended: finishDrag(at: point, modifiers)
            case .cancelled, .failed: model.cancelDrag()
            default: break
            }
            updateDrawing()
        }

        func finishDrag(at point: CGPoint, _ modifiers: CanvasDrag.Modifiers = []) {
            let created = model.release(at: point, modifiers: modifiers)
            modelDidChange()
            if let created, let object = model.session.drawing.object(created) { beginEditing(object) }
        }

        @objc private func didTap(_ tap: UITapGestureRecognizer) { pageTapped(at: tap.location(in: content)) }

        /// The first tap selects, and the next one on the same object opens its label.
        func pageTapped(at point: CGPoint) {
            let object = model.object(at: point, unit: unit, reach: reach * 0.6)
            if let object, object.id == model.editingID { return }
            endEditing()
            if model.tool == .select, !model.selectsSeveral, let object, model.selection.contains(object.id),
               model.selection == model.page.expanded([object.id])
            {
                openLabel(of: object, at: point)
                return
            }
            model.press(at: point, unit: unit, reach: reach, modifiers: modifiers)
            finishDrag(at: point)
            if textView == nil { becomeFirstResponder() }
        }

        private func openLabel(of object: DrawingObject, at point: CGPoint) {
            beginEditing(object)
            guard let textView, let spot = LabelSpot(object, on: model.page) else { return }
            // Inside a rotated shape the text has turned away from the finger, so the cursor goes to the end.
            let position = spot.isTurned ? textView.endOfDocument : textView.closestPosition(to: content.convert(point, to: textView))
            if let position { textView.selectedTextRange = textView.textRange(from: position, to: position) }
            // UIKit reports only changes, and the cursor of a new text view may already be where the tap was.
            textView.editor.viewSelectionDidChange()
            scrollToCursor()
        }

        // MARK: Keyboard

        override var canBecomeFirstResponder: Bool { canEdit }

        override var keyCommands: [UIKeyCommand]? {
            func command(_ input: String, _ modifiers: UIKeyModifierFlags, _ action: Selector) -> UIKeyCommand {
                let command = UIKeyCommand(input: input, modifierFlags: modifiers, action: action)
                command.wantsPriorityOverSystemBehavior = true
                return command
            }
            let arrows = [UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow, UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow]
            return arrows.flatMap { [command($0, [], #selector(nudge)), command($0, .shift, #selector(nudge))] } + [
                command("\u{8}", [], #selector(deleteSelection)), command(UIKeyCommand.inputDelete, [], #selector(deleteSelection)),
                command("d", .command, #selector(duplicateSelection)), command("\r", [], #selector(editSelection)),
                command(UIKeyCommand.inputEscape, [], #selector(escape)),
            ]
        }

        override func copy(_: Any?) { model.perform(.copy) }
        override func cut(_: Any?) { model.perform(.cut) }
        override func paste(_: Any?) { model.perform(.paste) }
        override func selectAll(_: Any?) { model.perform(.selectAll) }

        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            switch action {
            case #selector(copy(_:)): model.canPerform(.copy)
            case #selector(cut(_:)): model.canPerform(.cut)
            case #selector(paste(_:)): model.canPerform(.paste)
            case #selector(selectAll(_:)): model.canPerform(.selectAll)
            default: super.canPerformAction(action, withSender: sender)
            }
        }

        // MARK: Labels

        fileprivate func beginEditing(_ object: DrawingObject) {
            guard let spot = LabelSpot(object, on: model.page),
                  let editor = try? LabelEditor(source: spot.label.text, style: spot.label.style, width: spot.width) else { return }
            let view = LabelTextView(editor: editor, cursorColor: .systemBlue)
            view.onFinish = { [weak self] in self?.endEditing() }
            view.documentUndoManager = undoManager
            editor.onChange = { [weak self] in self?.labelDidChange(spot) }
            textView = view
            model.beginEditing(spot.id)
            view.frame = spot.frame(height: editor.geometry.height)
            content.addSubview(view)
            settleZoom()
            view.becomeFirstResponder()
            updateDrawing()
        }

        private func endEditing() {
            guard textView != nil else { return }
            removeTextView()
            model.endEditing()
            updateDrawing()
        }

        private func removeTextView() {
            let view = textView
            textView = nil
            view?.resignFirstResponder()
            view?.removeFromSuperview()
        }

        private func labelDidChange(_ spot: LabelSpot) {
            guard let editor = textView?.editor else { return }
            let height = editor.geometry.height
            model.setText(editor.session.source, height: height, of: spot.id)
            textView?.frame = spot.frame(height: height)
            updateDrawing()
            scrollToCursor()
        }

        private func scrollToCursor() {
            guard let textView, let range = textView.selectedTextRange else { return }
            let cursor = textView.convert(textView.caretRect(for: range.end), to: content)
            guard cursor.minX.isFinite, cursor.minY.isFinite else { return }
            scroll.scrollRectToVisible(content.convert(cursor.insetBy(dx: -20, dy: -20), to: scroll), animated: true)
        }

        @objc private func keyboardWillChange(_ note: Notification) {
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect, let window else { return }
            let covered = bounds.intersection(convert(frame, from: window.screen.coordinateSpace)).height
            keyboardHeight = covered.isFinite ? covered : 0
            centerContent()
            scrollToCursor()
        }

        private var keyboardHeight: CGFloat = 0

        // MARK: Pan and zoom

        func modelDidChange() {
            // Undo, or a new version of the file, can end editing.
            if model.editingID == nil, textView != nil { removeTextView() }
            fitToPage()
            centerContent()
            updateDrawing()
        }

        func setZoom(_ zoom: CGFloat) {
            // Until the model hears of a new zoom, it still has the old one, which must not be applied again.
            guard zoom != modelZoom else { return }
            modelZoom = zoom
            guard fittedWidth > 0, abs(scroll.zoomScale - zoom) > 0.001 else { return }
            followsWidth = false
            scroll.setZoomScale(zoom, animated: false)
            settleZoom()
            scrollToCursor()
        }

        func viewForZooming(in _: UIScrollView) -> UIView? { content }
        func scrollViewDidScroll(_: UIScrollView) { updateDrawing() }

        func scrollViewDidZoom(_: UIScrollView) {
            centerContent()
            updateDrawing()
        }

        func scrollViewDidEndZooming(_: UIScrollView, with _: UIView?, atScale _: CGFloat) {
            followsWidth = false
            settleZoom()
        }

        /// Redraws the text view's glyphs at the new size. During a pinch they are only stretched.
        private func settleZoom() {
            textView?.drawingScale = traitCollection.displayScale * scroll.zoomScale
            onZoom(scroll.zoomScale)
        }

        private func centerContent() {
            let horizontal = max(0, (bounds.width - content.frame.width) / 2)
            let vertical = max(0, (bounds.height - content.frame.height) / 2)
            let inset = UIEdgeInsets(top: vertical, left: horizontal, bottom: max(vertical, keyboardHeight), right: horizontal)
            if scroll.contentInset != inset { scroll.contentInset = inset }
        }

        private func updateDrawing() {
            drawing.origin = content.convert(CGPoint.zero, to: drawing)
            drawing.zoom = scroll.zoomScale
            drawing.editedLabel = editedLabel(model.editingID, textView)
            drawing.accent = canEdit ? accent : nil
            let visible = convert(bounds, to: content)
            model.visibleCenter = CGPoint(x: visible.midX, y: visible.midY)
            drawing.setNeedsDisplay()
        }
    }

    /// What the keys of a keyboard do.
    private extension CanvasView {
        @objc func nudge(_ command: UIKeyCommand) {
            let step = command.modifierFlags.contains(.shift) ? 10.0 : 1
            switch command.input {
            case UIKeyCommand.inputLeftArrow: model.nudge(x: -step, y: 0)
            case UIKeyCommand.inputRightArrow: model.nudge(x: step, y: 0)
            case UIKeyCommand.inputUpArrow: model.nudge(x: 0, y: -step)
            default: model.nudge(x: 0, y: step)
            }
        }

        @objc func deleteSelection() { model.perform(.delete) }
        @objc func duplicateSelection() { model.perform(.duplicate) }
        @objc func escape() { if model.tool != .select { model.tool = .select } else { model.select([]) } }
        @objc func editSelection() {
            if model.selection.count == 1, let object = model.selection.first.flatMap(model.session.drawing.object) { beginEditing(object) }
        }
    }

    private final class DrawingView: UIView {
        private let model: DocumentModel
        var origin = CGPoint.zero
        var zoom: CGFloat = 1
        var editedLabel: DrawingRenderer.EditedLabel?
        /// Nil on a device that only shows drawings.
        var accent: UIColor?

        init(model: DocumentModel) {
            self.model = model
            super.init(frame: .zero)
            isOpaque = false
            contentMode = .redraw
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { nil }

        override func draw(_: CGRect) {
            guard let context = UIGraphicsGetCurrentContext() else { return }
            context.translateBy(x: origin.x, y: origin.y)
            context.scaleBy(x: zoom, y: zoom)
            let grid = accent != nil && model.preferences.usesGrid ? CanvasPreferences.gridStep : nil
            model.renderer.draw(model.shownPage, grid: grid, editing: editedLabel, in: context)
            if let accent {
                CanvasOverlay(model: model, accent: accent.resolvedColor(with: traitCollection).cgColor, unit: 1 / zoom, handleSize: 12).draw(in: context)
            }
        }
    }

    struct Canvas: UIViewRepresentable {
        let model: DocumentModel
        @Binding var zoom: CGFloat
        let background: UIColor
        let accent: UIColor

        func makeUIView(context _: Context) -> CanvasView {
            let view = CanvasView(model: model)
            view.onZoom = { new in
                // Zooming can end while SwiftUI is updating, when it does not accept changes.
                Task { @MainActor in if abs(zoom - new) > 0.001 { zoom = new } }
            }
            return view
        }

        func updateUIView(_ view: CanvasView, context _: Context) {
            view.backgroundColor = background
            view.accent = accent
            // Redraw when any of these changes.
            _ = (model.session.drawing, model.editingID, model.selection, model.preview, model.tool, model.preferences.usesGrid)
            view.modelDidChange()
            view.setZoom(zoom)
        }
    }
#endif
