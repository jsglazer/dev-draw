#if os(macOS)
    import AppKit
    @testable import DevDraw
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
        private let scene = ProofScene()
        private let window: ClickWindow
        private let canvas: CanvasView

        init() {
            canvas = CanvasView(scene: scene)
            window = ClickWindow(contentRect: CGRect(origin: .zero, size: ProofScene.pageSize), styleMask: .titled, backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentView = canvas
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
            let shape = try #require(scene.shapes.first { $0.id == "bad" })
            try click(x: shape.frame.minX + shape.padding + 1, y: shape.frame.midY - 8)
            #expect(scene.editingID == "bad")
            #expect(textView?.displaySelection == 0 ..< 0)
            textView?.insertText("X", replacementRange: NSRange(location: NSNotFound, length: 0))
            #expect(scene.shapes.first { $0.id == "bad" }?.text.hasPrefix("XA broken") == true)
        }

        @Test func clickingInTheMiddleSelectsNothing() throws {
            let shape = try #require(scene.shapes.first { $0.id == "bad" })
            try click(x: shape.frame.midX, y: shape.frame.midY - 8)
            let selection = try #require(textView?.displaySelection)
            #expect(selection.isEmpty)
            #expect(selection.lowerBound > 5 && selection.lowerBound < 40)
        }

        @Test func clickingAnEquationShowsItsSource() throws {
            let shape = try #require(scene.shapes.first { $0.id == "ellipse" })
            // The display equation is the last thing in the ellipse.
            try click(x: shape.frame.midX, y: shape.frame.midY + 25)
            #expect(textView?.string.contains("$$\\int_0^1 f(x)\\,dx$$") == true)
        }

        @Test func clickingAwayOrPressingEscapeEndsEditing() throws {
            try click(x: 200, y: 660)
            #expect(scene.editingID == "empty")
            try click(x: 1170, y: 10)
            #expect(scene.editingID == nil)
            #expect(textView == nil)
            try click(x: 200, y: 660)
            textView?.cancelOperation(nil)
            #expect(scene.editingID == nil)
        }

        @Test func editingARotatedLabelKeepsItsAngle() throws {
            let before = try #require(scene.shapes.first { $0.id == "rotated" })
            try click(x: before.frame.midX, y: before.frame.midY)
            #expect(scene.editingID == "rotated")
            textView?.insertText("!", replacementRange: NSRange(location: NSNotFound, length: 0))
            let after = try #require(scene.shapes.first { $0.id == "rotated" })
            #expect(after.text == before.text + "!")
            #expect(after.degrees == before.degrees)
            #expect(after.frame == before.frame)
        }

        @Test func resetClosesTheEditor() throws {
            try click(x: 200, y: 660)
            textView?.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
            scene.reset()
            canvas.sceneDidChange()
            #expect(textView == nil)
            #expect(scene.shapes.last?.text == "")
        }
    }
#endif
