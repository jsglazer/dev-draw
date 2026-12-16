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

        /// The first tap selects and the second opens the label.
        private func tapTwice(_ x: CGFloat, _ y: CGFloat) { for _ in 0 ..< 2 { canvas.pageTapped(at: CGPoint(x: x, y: y)) } }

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
                        tapTwice(point.x, point.y)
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
            tapTwice(shape.rect.minX + shape.padding, shape.rect.minY + shape.padding + 12)
            #expect(model.editingID == "intro")
            #expect(canvas.textView?.text.hasPrefix("# Text and math test") == true)
        }

        @Test func editingARotatedLabelKeepsItsAngle() throws {
            let before = try shape("rotated")
            tapTwice(before.rect.midX, before.rect.midY)
            canvas.textView?.insertText("!")
            let after = try shape("rotated")
            #expect(after.text == before.text + "!")
            #expect(after.rotation == before.rotation)
            #expect(after.rect == before.rect)
        }

        /// The text being edited must be as sharp as the rest of the page, including paragraphs typed after zooming.
        /// The screen can be updated before it knows which zoom fitting the page has led to.
        @Test func aLateUpdateDoesNotUndoFittingThePage() throws {
            let canvas = CanvasView(model: model)
            canvas.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
            canvas.layoutIfNeeded()
            let scroll = try #require(canvas.subviews.compactMap { $0 as? UIScrollView }.first)
            let fitted = scroll.zoomScale
            #expect(abs(model.page.home.width * fitted - 390) < 1)
            // It opens at the top left corner of the drawing.
            let corner = canvas.convert(CGPoint.zero, to: scroll.subviews[0])
            #expect(abs(corner.x - model.page.home.x) < 1 && abs(corner.y - model.page.home.y) < 1, "\(corner)")
            canvas.setZoom(1)
            #expect(scroll.zoomScale == fitted)
            canvas.setZoom(fitted)
            canvas.setZoom(1)
            #expect(scroll.zoomScale == 1)
        }

        @Test func editedTextIsDrawnAtTheZoomedResolution() async throws {
            tapTwice(200, 250)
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

        @Test func aFingerDragsOnlyWhatIsSelected() throws {
            let before = try shape("empty")
            #expect(!canvas.canvasDragBegins(at: CGPoint(x: 200, y: 660)), "scrolls instead")
            canvas.pageTapped(at: CGPoint(x: 200, y: 660))
            #expect(model.selection == ["empty"] && canvas.textView == nil)
            #expect(canvas.canvasDragBegins(at: CGPoint(x: 200, y: 660)))
            model.move(to: CGPoint(x: 250, y: 700))
            canvas.finishDrag(at: CGPoint(x: 250, y: 700))
            #expect(try shape("empty").x == before.x + 50 && shape("empty").y == before.y + 40)
            #expect(!canvas.canvasDragBegins(at: CGPoint(x: 1170, y: 10)))
        }

        @Test func severalCanBeSelectedByTouch() {
            model.selectsSeveral = true
            canvas.pageTapped(at: CGPoint(x: 200, y: 660))
            canvas.pageTapped(at: CGPoint(x: 100, y: 200))
            #expect(model.selection == ["empty", "ols"])
            canvas.pageTapped(at: CGPoint(x: 200, y: 660))
            #expect(model.selection == ["ols"] && canvas.textView == nil)
            #expect(canvas.canvasDragBegins(at: CGPoint(x: 1170, y: 10)), "a rectangle that selects")
        }

        @Test func drawingByTouch() {
            model.tool = .shape(.text)
            canvas.pageTapped(at: CGPoint(x: 400, y: 740))
            #expect(model.editingID == "text-1" && canvas.textView != nil)
            canvas.textView?.insertText("hello")
            canvas.pageTapped(at: CGPoint(x: 1170, y: 10))
            #expect(model.shape("text-1")?.text == "hello")
        }

        @Test func aPolygonIsDrawnTapByTap() throws {
            model.tool = .polygon
            for (x, y) in [(700.0, 600.0), (900, 600), (800, 750)] { canvas.pageTapped(at: CGPoint(x: x, y: y)) }
            #expect(model.corners.count == 3 && !model.session.canUndo && model.canUndo)
            model.undo()
            #expect(model.corners.count == 2)
            canvas.pageTapped(at: CGPoint(x: 800, y: 750))
            canvas.pageTapped(at: CGPoint(x: 705, y: 605))
            let shape = try #require(model.shapes.last)
            #expect(shape.kind == .path && shape.isClosed && model.selection == [shape.id] && model.tool == .select)
            // A tap inside opens its text.
            canvas.pageTapped(at: CGPoint(x: 800, y: 650))
            canvas.textView?.insertText("inside")
            #expect(model.shape(shape.id)?.text == "inside")
        }

        @Test func thePageIsShownWhenItGetsAnotherSize() throws {
            let scroll = try #require(canvas.subviews.compactMap { $0 as? UIScrollView }.first)
            scroll.contentOffset = .zero
            model.perform([.setPaper(Paper.Format.letter.paper, page: model.page.id)])
            canvas.modelDidChange()
            let shown = canvas.convert(canvas.bounds, to: scroll.subviews[0])
            #expect(shown.minX <= model.page.home.x && shown.maxX >= model.page.home.width, "\(shown)")
        }

        @Test func theKeysFollowTheShortcuts() throws {
            let commands = try #require(canvas.keyCommands)
            let duplicate = try #require(commands.first { $0.propertyList as? String == "duplicate" })
            let action = try #require(duplicate.action)
            let key = try #require(Shortcuts.shared[.object(.duplicate)])
            #expect(duplicate.input == key.input && duplicate.modifierFlags == key.flags)
            let count = model.shapes.count
            model.select(["empty"])
            canvas.perform(action, with: duplicate)
            #expect(model.shapes.count == count + 1)
            tapTwice(200, 660)
            #expect(canvas.keyCommands?.contains { $0.input == UIKeyCommand.inputLeftArrow } == false, "The arrows move the cursor of an open label")
        }

        @Test func tappingAwayAndUndoEndEditing() throws {
            tapTwice(200, 660)
            #expect(model.editingID == "empty")
            canvas.pageTapped(at: CGPoint(x: 1170, y: 10))
            #expect(model.editingID == nil)
            #expect(canvas.textView == nil)
            tapTwice(200, 660)
            canvas.textView?.insertText("x")
            model.undo()
            canvas.modelDidChange()
            #expect(canvas.textView == nil)
            #expect(try shape("empty").text == "")
        }
    }
#endif
