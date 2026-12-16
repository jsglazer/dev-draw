#if os(macOS)
    import AppKit
    @testable import DevDraw
    import DevDrawCore
    import DevDrawRender
    import Testing

    /// Hands the text view the mouse-up it waits for. Events posted to the app's queue come back with other coordinates.
    private final class ClickWindow: NSWindow {
        var mouseUp: NSEvent?

        override func nextEvent(
            matching mask: NSEvent.EventTypeMask, until date: Date?, inMode mode: RunLoop.Mode, dequeue: Bool,
        ) -> NSEvent? {
            guard mask.contains(.leftMouseUp), let event = mouseUp else {
                return super.nextEvent(matching: mask, until: date, inMode: mode, dequeue: dequeue)
            }
            if dequeue { mouseUp = nil }
            return event
        }
    }

    /// Real mouse events on the real canvas, in a window that is never shown.
    @MainActor
    @Suite(.serialized)
    struct CanvasTests {
        private let model: DocumentModel
        private let window: ClickWindow
        private let canvas: CanvasView

        init() throws {
            model = try .sample()
            canvas = CanvasView(model: model)
            window = ClickWindow(
                contentRect: CGRect(origin: .zero, size: CGSize(width: 1180, height: 820)),
                styleMask: .titled,
                backing: .buffered,
                defer: true,
            )
            window.isReleasedWhenClosed = false
            window.contentView = canvas
            window.orderFrontRegardless() // TextKit selects differently in a window that is not on screen
        }

        private var textView: LabelTextView? { canvas.subviews.compactMap { $0 as? LabelTextView }.first }

        private func click(x: CGFloat, y: CGFloat) throws {
            let point = canvas.convert(CGPoint(x: x, y: y), to: nil)
            func event(_ type: NSEvent.EventType) throws -> NSEvent {
                try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            }
            window.mouseUp = try event(.leftMouseUp)
            try canvas.mouseDown(with: event(.leftMouseDown))
        }

        @Test func clickingALabelPutsTheCursorWhereTheClickWas() throws {
            let shape = try #require(model.shapes.first { $0.id == "bad" })
            try click(x: shape.rect.minX + shape.padding + 1, y: shape.rect.midY - 8)
            #expect(model.editingID == "bad")
            #expect(textView?.displaySelection == 0 ..< 0)
            textView?.insertText("X", replacementRange: NSRange(location: NSNotFound, length: 0))
            #expect(model.shapes.first { $0.id == "bad" }?.text.hasPrefix("XA broken") == true)
        }

        @Test func clickingInTheMiddleSelectsNothing() throws {
            let shape = try #require(model.shapes.first { $0.id == "bad" })
            try click(x: shape.rect.midX, y: shape.rect.midY - 8)
            let selection = try #require(textView?.displaySelection)
            #expect(selection.isEmpty)
            #expect(selection.lowerBound > 5 && selection.lowerBound < 40)
        }

        /// Every line must be reachable, and a click that does not move must not select anything, wherever it lands.
        @Test func everyClickPlacesTheCursorOnItsLine() throws {
            var problems: [String] = []
            for shape in model.shapes where shape.rotation == 0 {
                let layout = try LabelLayout(source: shape.text, style: shape.label.style, width: shape.textWidth).geometry
                let origin = shape.origin(textHeight: layout.height)
                for (index, line) in layout.lines.enumerated() {
                    for step in stride(from: 0, to: max(line.width, 1), by: 1) {
                        let point = CGPoint(x: origin.x + line.x + step, y: origin.y + line.baseline - 4)
                        guard shape.frame.contains(x: point.x, y: point.y) else { continue } // an equation that sticks out
                        try click(x: point.x, y: point.y)
                        let view = try #require(textView)
                        // Positions in the label as it looked when it was clicked.
                        let caret = try ComposedLabel(ParsedLabel(shape.text), canTypeset: LabelTextBuilder.canTypeset)
                            .displayPosition(of: view.editor.session.selection.lowerBound)
                        if !view.displaySelection.isEmpty { problems.append("\(shape.id) line \(index) + \(step): selected \(view.displaySelection)") }
                        if caret < line.start || caret > line.start + line.length { problems.append("\(shape.id) line \(index) + \(step): cursor \(caret)") }
                        view.cancelOperation(nil)
                    }
                }
            }
            #expect(problems.isEmpty, "\(problems.count): \(problems.prefix(8).joined(separator: "\n"))")
        }

        @Test func clickingAnEquationShowsItsSource() throws {
            let shape = try #require(model.shapes.first { $0.id == "ellipse" })
            // The display equation is the last thing in the ellipse.
            try click(x: shape.rect.midX, y: shape.rect.midY + 25)
            #expect(textView?.string.contains("$$\\int_0^1 f(x)\\,dx$$") == true)
        }

        @Test func clickingAwayOrPressingEscapeEndsEditing() throws {
            try click(x: 200, y: 660)
            #expect(model.editingID == "empty")
            try click(x: 1170, y: 10)
            #expect(model.editingID == nil)
            #expect(textView == nil)
            try click(x: 200, y: 660)
            textView?.cancelOperation(nil)
            #expect(model.editingID == nil)
        }

        @Test func editingARotatedLabelKeepsItsAngle() throws {
            let before = try #require(model.shapes.first { $0.id == "rotated" })
            try click(x: before.rect.midX, y: before.rect.midY)
            #expect(model.editingID == "rotated")
            textView?.insertText("!", replacementRange: NSRange(location: NSNotFound, length: 0))
            let after = try #require(model.shapes.first { $0.id == "rotated" })
            #expect(after.text == before.text + "!")
            #expect(after.rotation == before.rotation)
            #expect(after.rect == before.rect)
        }

        /// Undo first takes back what was typed into the open label, then the change before that, which closes the label.
        @Test func undoGoesFromTheLabelToTheDrawing() throws {
            let manager = DocumentUndoManager(model: model)
            try click(x: 200, y: 660)
            textView?.insertText("first", replacementRange: NSRange(location: NSNotFound, length: 0))
            textView?.cancelOperation(nil)
            #expect(manager.canUndo)
            try click(x: 200, y: 660)
            textView?.documentUndoManager = manager
            textView?.insertText(" ", replacementRange: NSRange(location: NSNotFound, length: 0))
            let undo = try #require(textView?.undoManager)
            undo.undo()
            #expect(model.shape("empty")?.text == "first" && textView != nil)
            #expect(undo.canUndo)
            undo.undo()
            canvas.modelDidChange()
            #expect(textView == nil && model.shape("empty")?.text == "" && !manager.canUndo)
            manager.redo()
            #expect(model.shape("empty")?.text == "first")
        }

        /// Objects left of or above the sheet make the page larger. Clicks must still land on them.
        @Test func thePageCanStartBelowZero() throws {
            let text = String(decoding: DrawingText.file("hello", x: -300), as: UTF8.self)
            let model = try DocumentModel(session: DrawingSession(Array(text.utf8)))
            let canvas = CanvasView(model: model)
            #expect(canvas.bounds == CGRect(x: -340, y: 0, width: 1520, height: 820))
            #expect(canvas.frame.size == canvas.bounds.size)
            #expect(model.topShape(at: CGPoint(x: -250, y: 120))?.id == "a")
        }
    }
#endif
