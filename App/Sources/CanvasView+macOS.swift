#if os(macOS)
    import AppKit
    import DevDrawRender
    import SwiftUI

    /// The page on the Mac. The scroll view around it does the zooming, so the page and the text view always work at 100%.
    final class CanvasView: NSView {
        private let scene: ProofScene
        private let renderer = SceneRenderer()
        private var textView: LabelTextView?

        init(scene: ProofScene) {
            self.scene = scene
            super.init(frame: CGRect(origin: .zero, size: ProofScene.pageSize))
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { nil }

        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }

        override func draw(_: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            let overflows = textView?.editor.geometry.overflowingEquations.isEmpty == false
            renderer.draw(scene, in: context, editingOverflows: overflows)
        }

        override func mouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            let shape = scene.topShape(at: point)
            endEditing()
            guard let shape else { return }
            beginEditing(shape)
            // The same click places the cursor. Inside a rotated shape it has moved, so the cursor goes to the end instead.
            if shape.degrees == 0 { textView?.mouseDown(with: event) } else { textView?.setSelectedRange(NSRange(location: .max, length: 0)) }
        }

        func sceneDidChange() {
            // Reset removes the shape's edits while its text view may still be open.
            if scene.editingID == nil, textView != nil { removeTextView() }
            needsDisplay = true
        }

        private func beginEditing(_ shape: ProofShape) {
            guard let editor = try? LabelEditor(source: shape.text, style: shape.style, width: shape.textWidth) else { return }
            let view = LabelTextView(editor: editor, cursorColor: .black)
            view.onFinish = { [weak self] in self?.endEditing() }
            editor.onChange = { [weak self] in self?.labelDidChange(shape) }
            textView = view
            scene.beginEditing(shape.id)
            place(view, in: shape)
            addSubview(view)
            window?.makeFirstResponder(view)
            needsDisplay = true
        }

        private func endEditing() {
            guard textView != nil else { return }
            removeTextView()
            scene.endEditing()
            needsDisplay = true
        }

        private func removeTextView() {
            let view = textView
            textView = nil
            view?.removeFromSuperview()
            window?.makeFirstResponder(self)
        }

        private func labelDidChange(_ shape: ProofShape) {
            guard let textView else { return }
            scene.setText(textView.editor.session.source, of: shape.id)
            place(textView, in: shape)
            needsDisplay = true
        }

        private func place(_ view: LabelTextView, in shape: ProofShape) {
            let height = view.editor.geometry.height
            view.frame = CGRect(origin: shape.textOrigin(height: height), size: CGSize(width: shape.textWidth, height: height))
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
        let scene: ProofScene
        @Binding var zoom: CGFloat
        let background: NSColor

        func makeCoordinator() -> Coordinator { Coordinator(zoom: $zoom) }

        func makeNSView(context: Context) -> NSScrollView {
            let scroll = NSScrollView()
            let clip = CenteringClipView()
            clip.drawsBackground = false
            scroll.contentView = clip
            scroll.documentView = CanvasView(scene: scene)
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
            _ = (scene.shapes, scene.editingID) // Redraw when either changes.
            (scroll.documentView as? CanvasView)?.sceneDidChange()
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
