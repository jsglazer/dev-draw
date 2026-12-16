#if os(iOS)
    import DevDrawRender
    import SwiftUI
    import UIKit

    /// The page on iPad and iPhone.
    ///
    /// The drawing view is as large as the window and redraws with the current pan and zoom, so it stays sharp without a huge backing store. The scroll
    /// view above it is transparent: it handles the gestures and carries the text view, which it scales along with the page.
    final class CanvasView: UIView, UIScrollViewDelegate {
        private let scene: ProofScene
        private let drawing: DrawingView
        private let scroll = UIScrollView()
        private let content = UIView(frame: CGRect(origin: .zero, size: ProofScene.pageSize))
        private(set) var textView: LabelTextView?
        private var fittedWidth: CGFloat = 0
        /// The page follows the width of the window until the user picks a zoom.
        private var followsWidth = true
        var onZoom: (CGFloat) -> Void = { _ in }

        /// iPhone is for viewing only.
        private let canEdit = UIDevice.current.userInterfaceIdiom == .pad

        init(scene: ProofScene) {
            self.scene = scene
            drawing = DrawingView(scene: scene)
            super.init(frame: .zero)
            scroll.delegate = self
            scroll.minimumZoomScale = ZoomRange.minimum
            scroll.maximumZoomScale = ZoomRange.maximum
            scroll.contentInsetAdjustmentBehavior = .never
            scroll.alwaysBounceVertical = true
            scroll.alwaysBounceHorizontal = true
            scroll.contentSize = content.bounds.size
            scroll.addSubview(content)
            addSubview(drawing)
            addSubview(scroll)
            if canEdit { content.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(didTap))) }
            NotificationCenter.default.addObserver(
                self, selector: #selector(keyboardWillChange), name: UIResponder.keyboardWillChangeFrameNotification, object: nil,
            )
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            drawing.frame = bounds
            scroll.frame = bounds
            if followsWidth, bounds.width > 0, bounds.width != fittedWidth {
                fittedWidth = bounds.width
                scroll.zoomScale = min(1.5, max(ZoomRange.minimum, bounds.width / ProofScene.pageSize.width))
                settleZoom()
            }
            centerContent()
            updateDrawing()
        }

        // MARK: Editing

        @objc private func didTap(_ tap: UITapGestureRecognizer) { pageTapped(at: tap.location(in: content)) }

        func pageTapped(at point: CGPoint) {
            let shape = scene.topShape(at: point)
            if let shape, shape.id == scene.editingID { return }
            endEditing()
            guard let shape else { return }
            beginEditing(shape)
            guard let textView else { return }
            // Inside a rotated shape the text has turned away from the finger, so the cursor goes to the end.
            let position = shape.degrees == 0 ? textView.closestPosition(to: content.convert(point, to: textView)) : textView.endOfDocument
            if let position { textView.selectedTextRange = textView.textRange(from: position, to: position) }
            // UIKit reports only changes, and the cursor of a new text view may already be where the tap was.
            textView.editor.viewSelectionDidChange()
            scrollToCursor()
        }

        private func beginEditing(_ shape: ProofShape) {
            guard let editor = try? LabelEditor(source: shape.text, style: shape.style, width: shape.textWidth) else { return }
            let view = LabelTextView(editor: editor, cursorColor: .systemBlue)
            view.onFinish = { [weak self] in self?.endEditing() }
            editor.onChange = { [weak self] in self?.labelDidChange(shape) }
            textView = view
            scene.beginEditing(shape.id)
            place(view, in: shape)
            content.addSubview(view)
            settleZoom()
            view.becomeFirstResponder()
            updateDrawing()
        }

        private func endEditing() {
            guard textView != nil else { return }
            removeTextView()
            scene.endEditing()
            updateDrawing()
        }

        private func removeTextView() {
            let view = textView
            textView = nil
            view?.resignFirstResponder()
            view?.removeFromSuperview()
        }

        private func labelDidChange(_ shape: ProofShape) {
            guard let textView else { return }
            scene.setText(textView.editor.session.source, of: shape.id)
            place(textView, in: shape)
            updateDrawing()
            scrollToCursor()
        }

        private func place(_ view: LabelTextView, in shape: ProofShape) {
            let height = view.editor.geometry.height
            view.frame = CGRect(origin: shape.textOrigin(height: height), size: CGSize(width: shape.textWidth, height: height))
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

        func sceneDidChange() {
            // Reset removes the shape's edits while its text view may still be open.
            if scene.editingID == nil, textView != nil { removeTextView() }
            updateDrawing()
        }

        func setZoom(_ zoom: CGFloat) {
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
            drawing.editingOverflows = textView?.editor.geometry.overflowingEquations.isEmpty == false
            drawing.setNeedsDisplay()
        }
    }

    private final class DrawingView: UIView {
        private let scene: ProofScene
        private let renderer = SceneRenderer()
        var origin = CGPoint.zero
        var zoom: CGFloat = 1
        var editingOverflows = false

        init(scene: ProofScene) {
            self.scene = scene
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
            renderer.draw(scene, in: context, editingOverflows: editingOverflows)
        }
    }

    struct Canvas: UIViewRepresentable {
        let scene: ProofScene
        @Binding var zoom: CGFloat
        let background: UIColor

        func makeUIView(context _: Context) -> CanvasView {
            let view = CanvasView(scene: scene)
            view.onZoom = { new in
                // Zooming can end while SwiftUI is updating, when it does not accept changes.
                Task { @MainActor in if abs(zoom - new) > 0.001 { zoom = new } }
            }
            return view
        }

        func updateUIView(_ view: CanvasView, context _: Context) {
            view.backgroundColor = background
            _ = (scene.shapes, scene.editingID) // Redraw when either changes.
            view.sceneDidChange()
            view.setZoom(zoom)
        }
    }
#endif
