#if os(macOS)
    import AppKit
    import DevDrawCore
    import DevDrawRender
    import SwiftUI

    /// The page on the Mac. The scroll view around it does the zooming, so the page and the text view always work at 100%.
    final class CanvasView: NSView {
        private let model: DocumentModel
        private let renderer = DrawingRenderer()
        private var textView: LabelTextView?

        init(model: DocumentModel) {
            self.model = model
            super.init(frame: .zero)
            model.isComposing = { [weak self] in self?.textView?.isComposing == true }
            fitToPage()
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { nil }

        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }

        override func draw(_: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            renderer.draw(model.page, editing: editedLabel(model.editingID, textView), in: context)
        }

        override var undoManager: UndoManager? { (model.host as? NSDocument)?.undoManager }

        /// Makes the view as large as the page. Its own coordinates are those of the page, which may start left of or above zero.
        private func fitToPage() {
            let area = model.page.area
            let bounds = CGRect(x: area.x, y: area.y, width: area.width, height: area.height)
            guard bounds != self.bounds else { return }
            setFrameSize(bounds.size)
            setBoundsOrigin(bounds.origin)
        }

        override func mouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            let shape = model.topShape(at: point)
            endEditing()
            guard let shape else { return }
            beginEditing(shape)
            // The same click places the cursor. Inside a rotated shape it has moved, so the cursor goes to the end instead.
            if shape.rotation == 0 { textView?.mouseDown(with: event) } else { textView?.setSelectedRange(NSRange(location: .max, length: 0)) }
        }

        func modelDidChange() {
            // Undo, or a new version of the file, can end editing.
            if model.editingID == nil, textView != nil { removeTextView() }
            fitToPage()
            needsDisplay = true
        }

        private func beginEditing(_ shape: DrawingShape) {
            guard let editor = try? LabelEditor(source: shape.label.text, style: shape.label.style, width: shape.textWidth) else { return }
            let view = LabelTextView(editor: editor, cursorColor: .black)
            view.onFinish = { [weak self] in self?.endEditing() }
            view.documentUndoManager = undoManager
            editor.onChange = { [weak self] in self?.labelDidChange(shape) }
            textView = view
            model.beginEditing(shape.id)
            place(view, in: shape)
            addSubview(view)
            window?.makeFirstResponder(view)
            needsDisplay = true
        }

        private func endEditing() {
            guard textView != nil else { return }
            removeTextView()
            model.endEditing()
            needsDisplay = true
        }

        private func removeTextView() {
            let view = textView
            textView = nil
            view?.removeFromSuperview()
            window?.makeFirstResponder(self)
        }

        private func labelDidChange(_ shape: DrawingShape) {
            guard let textView else { return }
            model.setText(textView.editor.session.source, of: shape.id)
            place(textView, in: shape)
            needsDisplay = true
        }

        private func place(_ view: LabelTextView, in shape: DrawingShape) {
            let height = view.editor.geometry.height
            let origin = shape.textOrigin(height: height)
            view.frame = CGRect(origin: CGPoint(x: origin.x, y: origin.y), size: CGSize(width: shape.textWidth, height: height))
        }
    }

    /// Centres the page when the window is larger than it.
    private final class CenteringClipView: NSClipView {
        override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
            var bounds = super.constrainBoundsRect(proposed)
            guard let document = documentView else { return bounds }
            if bounds.width > document.frame.width { bounds.origin.x = (document.frame.width - bounds.width) / 2 }
            if bounds.height > document.frame.height { bounds.origin.y = (document.frame.height - bounds.height) / 2 }
            return bounds
        }
    }

    struct Canvas: NSViewRepresentable {
        let model: DocumentModel
        @Binding var zoom: CGFloat
        let background: NSColor

        func makeCoordinator() -> Coordinator { Coordinator(zoom: $zoom) }

        func makeNSView(context: Context) -> NSScrollView {
            let scroll = NSScrollView()
            let clip = CenteringClipView()
            clip.drawsBackground = false
            scroll.contentView = clip
            let canvas = CanvasView(model: model)
            scroll.documentView = canvas
            canvas.scroll(CGPoint(x: canvas.bounds.minX, y: canvas.bounds.minY))
            scroll.hasVerticalScroller = true
            scroll.hasHorizontalScroller = true
            scroll.allowsMagnification = true
            scroll.minMagnification = ZoomRange.minimum
            scroll.maxMagnification = ZoomRange.maximum
            context.coordinator.observe(scroll)
            return scroll
        }

        func updateNSView(_ scroll: NSScrollView, context _: Context) {
            scroll.backgroundColor = background
            _ = (model.session.drawing, model.editingID) // Redraw when either changes.
            (scroll.documentView as? CanvasView)?.modelDidChange()
            if abs(scroll.magnification - zoom) > 0.001 { scroll.magnification = zoom }
        }

        @MainActor
        final class Coordinator: NSObject {
            private let zoom: Binding<CGFloat>
            init(zoom: Binding<CGFloat>) { self.zoom = zoom }

            func observe(_ scroll: NSScrollView) {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(didMagnify), name: NSScrollView.didEndLiveMagnifyNotification, object: scroll,
                )
            }

            @objc private func didMagnify(_ note: Notification) {
                if let scroll = note.object as? NSScrollView { zoom.wrappedValue = scroll.magnification }
            }
        }
    }
#endif
