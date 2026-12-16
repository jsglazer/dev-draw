#if os(iOS)
    @testable import DevDraw
    import DevDrawCore
    import DevDrawRender
    import Testing
    import UIKit

    @MainActor
    @Suite(.serialized, .enabled { await UIDevice.current.userInterfaceIdiom == .pad })
    struct TouchCanvasTests {
        private let model: DocumentModel
        private let window: UIWindow
        private let canvas: CanvasView

        init() throws {
            // Text is drawn only in a window that belongs to the running app's model.
            window = try UIWindow(windowScene: #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
            model = try .sample()
            window.frame = CGRect(x: 0, y: 0, width: 1180, height: 820)
            canvas = CanvasView(model: model)
            canvas.frame = window.bounds
            window.addSubview(canvas)
            window.isHidden = false
            canvas.layoutIfNeeded()
        }

        private func shape(_ id: String) throws -> DrawingShape { try #require(model.shapes.first { $0.id == id }) }

        @Test func everyTapPlacesTheCursorOnItsLine() throws {
            var problems: [String] = []
            for shape in model.shapes where shape.rotation == 0 {
                let layout = try LabelLayout(source: shape.text, style: shape.label.style, width: shape.textWidth).geometry
                let origin = shape.origin(textHeight: layout.height)
                for (index, line) in layout.lines.enumerated() {
                    for step in stride(from: 0.5, to: max(line.width, 1), by: 12) {
                        let point = CGPoint(x: origin.x + line.x + step, y: origin.y + line.baseline - 4)
                        guard shape.frame.contains(x: point.x, y: point.y) else { continue } // an equation that sticks out
                        canvas.pageTapped(at: point)
                        let view = try #require(canvas.textView)
                        // Positions in the label as it looked when it was tapped.
                        let caret = try ComposedLabel(ParsedLabel(shape.text), canTypeset: LabelTextBuilder.canTypeset)
                            .displayPosition(of: view.editor.session.selection.lowerBound)
                        if caret < line.start || caret > line.start + line.length { problems.append("\(shape.id) line \(index) + \(step): cursor \(caret)") }
                        view.onFinish()
                    }
                }
            }
            #expect(problems.isEmpty, "\(problems.count): \(problems.prefix(8).joined(separator: "\n"))")
        }

        @Test func tappingTheStartOfALabelShowsItsMarkers() throws {
            let shape = try shape("intro")
            canvas.pageTapped(at: CGPoint(x: shape.rect.minX + shape.padding, y: shape.rect.minY + shape.padding + 12))
            #expect(model.editingID == "intro")
            #expect(canvas.textView?.text.hasPrefix("# Text and math test") == true)
        }

        @Test func editingARotatedLabelKeepsItsAngle() throws {
            let before = try shape("rotated")
            canvas.pageTapped(at: CGPoint(x: before.rect.midX, y: before.rect.midY))
            canvas.textView?.insertText("!")
            let after = try shape("rotated")
            #expect(after.text == before.text + "!")
            #expect(after.rotation == before.rotation)
            #expect(after.rect == before.rect)
        }

        /// The text being edited must be as sharp as the rest of the page, including paragraphs typed after zooming.
        @Test func editedTextIsDrawnAtTheZoomedResolution() async throws {
            canvas.pageTapped(at: CGPoint(x: 200, y: 250))
            canvas.setZoom(3)
            canvas.textView?.insertText("new\nparagraph $x$ ")
            try await Task.sleep(for: .milliseconds(200))
            let view = try #require(canvas.textView)
            func drawnLayers(in layer: CALayer) -> [CALayer] {
                (layer.contents == nil ? [] : [layer]) + (layer.sublayers ?? []).flatMap(drawnLayers)
            }
            let scales = drawnLayers(in: view.layer).map(\.contentsScale)
            #expect(scales.count >= 5)
            #expect(scales.allSatisfy { $0 == 3 * canvas.traitCollection.displayScale }, "\(scales)")
        }

        @Test func tappingAwayAndUndoEndEditing() throws {
            canvas.pageTapped(at: CGPoint(x: 200, y: 660))
            #expect(model.editingID == "empty")
            canvas.pageTapped(at: CGPoint(x: 1170, y: 10))
            #expect(model.editingID == nil)
            #expect(canvas.textView == nil)
            canvas.pageTapped(at: CGPoint(x: 200, y: 660))
            canvas.textView?.insertText("x")
            model.undo()
            canvas.modelDidChange()
            #expect(canvas.textView == nil)
            #expect(try shape("empty").text == "")
        }
    }
#endif
