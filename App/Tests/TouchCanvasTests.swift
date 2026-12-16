#if os(iOS)
    @testable import DevDraw
    import Testing
    import UIKit

    @MainActor
    @Suite(.serialized, .enabled { await UIDevice.current.userInterfaceIdiom == .pad })
    struct TouchCanvasTests {
        private let scene = ProofScene()
        private let window: UIWindow
        private let canvas: CanvasView

        init() throws {
            // Text is drawn only in a window that belongs to the running app's scene.
            window = try UIWindow(windowScene: #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
            window.frame = CGRect(x: 0, y: 0, width: 1180, height: 820)
            canvas = CanvasView(scene: scene)
            canvas.frame = window.bounds
            window.addSubview(canvas)
            window.isHidden = false
            canvas.layoutIfNeeded()
        }

        private func shape(_ id: String) throws -> ProofShape { try #require(scene.shapes.first { $0.id == id }) }

        @Test func tappingTheStartOfALabelShowsItsMarkers() throws {
            let shape = try shape("intro")
            canvas.pageTapped(at: CGPoint(x: shape.frame.minX + shape.padding, y: shape.frame.minY + shape.padding + 12))
            #expect(scene.editingID == "intro")
            #expect(canvas.textView?.text.hasPrefix("# Text and math test") == true)
        }

        @Test func editingARotatedLabelKeepsItsAngle() throws {
            let before = try shape("rotated")
            canvas.pageTapped(at: CGPoint(x: before.frame.midX, y: before.frame.midY))
            canvas.textView?.insertText("!")
            let after = try shape("rotated")
            #expect(after.text == before.text + "!")
            #expect(after.degrees == before.degrees)
            #expect(after.frame == before.frame)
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

        @Test func tappingAwayAndResetEndEditing() throws {
            canvas.pageTapped(at: CGPoint(x: 200, y: 660))
            #expect(scene.editingID == "empty")
            canvas.pageTapped(at: CGPoint(x: 1170, y: 10))
            #expect(scene.editingID == nil)
            #expect(canvas.textView == nil)
            canvas.pageTapped(at: CGPoint(x: 200, y: 660))
            canvas.textView?.insertText("x")
            scene.reset()
            canvas.sceneDidChange()
            #expect(canvas.textView == nil)
            #expect(try shape("empty").text == "")
        }
    }
#endif
