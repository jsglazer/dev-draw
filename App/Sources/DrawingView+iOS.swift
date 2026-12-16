#if os(iOS)
    import DevDrawCore
    import DevDrawRender
    import UIKit

    /// The picture of the page, as large as the window.
    final class DrawingView: UIView {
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
            model.renderer.draw(model.shownPage, grid: accent == nil ? nil : model.preferences.grid, editing: editedLabel, in: context)
            if let accent {
                CanvasOverlay(model: model, accent: accent.resolvedColor(with: traitCollection).cgColor, unit: 1 / zoom, handleSize: 12).draw(in: context)
            }
        }
    }
#endif
