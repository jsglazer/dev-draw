#if os(iOS)
    import DevDrawRender
    import SwiftUI
    import UIKit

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
            _ = (model.session.drawing, model.editingID, model.selection, model.preview, model.tool, model.preferences.grid, model.data.errors, model.corners,
                 FontLibrary.shared.version)
            view.modelDidChange()
            view.setZoom(zoom)
        }
    }
#endif
