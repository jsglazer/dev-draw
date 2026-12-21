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

        private func event(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, clicks: Int = 1, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(
                with: type, location: canvas.convert(CGPoint(x: x, y: y), to: nil), modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1,
            ))
        }

        private func press(x: CGFloat, y: CGFloat, _ flags: NSEvent.ModifierFlags = []) throws { try drag((x, y), (x, y), flags) }

        private func drag(_ from: (CGFloat, CGFloat), _ to: (CGFloat, CGFloat), _ flags: NSEvent.ModifierFlags = []) throws {
            try canvas.mouseDown(with: event(.leftMouseDown, from.0, from.1, flags))
            if from != to { try canvas.mouseDragged(with: event(.leftMouseDragged, to.0, to.1, flags)) }
            try canvas.mouseUp(with: event(.leftMouseUp, to.0, to.1, flags))
        }

        /// A double click, which opens the label.
        private func click(x: CGFloat, y: CGFloat) throws {
            try press(x: x, y: y)
            window.mouseUp = try event(.leftMouseUp, x, y, clicks: 2)
            try canvas.mouseDown(with: event(.leftMouseDown, x, y, clicks: 2))
            // The text view takes the second mouse-up if one opened. Otherwise it goes to the canvas.
            if textView == nil { try canvas.mouseUp(with: event(.leftMouseUp, x, y, clicks: 2)) }
            window.mouseUp = nil
        }

        private func key(_ characters: String, code: UInt16 = 0, _ flags: NSEvent.ModifierFlags = []) throws {
            try window.firstResponder?.keyDown(with: #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code,
            )))
        }

        // MARK: Selecting and drawing

        @Test func aClickSelectsAndADoubleClickEdits() throws {
            try press(x: 200, y: 660)
            #expect(model.selection == ["empty"] && model.editingID == nil && textView == nil)
            try press(x: 100, y: 200, .shift)
            #expect(model.selection == ["empty", "ols"])
            try press(x: 1170, y: 10)
            #expect(model.selection.isEmpty)
            try click(x: 200, y: 660)
            #expect(model.editingID == "empty" && textView != nil)
        }

        @Test func draggingIsShownAtOnceAndDoneWhenTheButtonComesUp() throws {
            let before = try #require(model.shape("empty"))
            try canvas.mouseDown(with: event(.leftMouseDown, 200, 660))
            try canvas.mouseDragged(with: event(.leftMouseDragged, 230, 640))
            #expect(model.shape("empty") == before && !model.session.canUndo)
            #expect(model.shownPage.objects.contains { if case let .shape(shape) = $0 { shape.id == "empty" && shape.x == before.x + 30 } else { false } })
            try canvas.mouseUp(with: event(.leftMouseUp, 240, 640))
            #expect(model.shape("empty")?.x == before.x + 40 && model.shape("empty")?.y == before.y - 20 && model.preview == nil)
            model.undo()
            #expect(model.shape("empty") == before && !model.session.canUndo)
        }

        @Test func aNewVersionOfTheFileEndsTheDrag() throws {
            try canvas.mouseDown(with: event(.leftMouseDown, 200, 660))
            try canvas.mouseDragged(with: event(.leftMouseDragged, 230, 640))
            let ticket = model.session.beginDiskRead()
            #expect(model.endDiskRead(.contents(Array(DrawingText.file("outside"))), ticket: ticket) == .loaded)
            #expect(model.preview == nil && model.selection.isEmpty)
            try canvas.mouseUp(with: event(.leftMouseUp, 240, 640))
            #expect(model.shape("a")?.text == "outside" && model.page.objects.count == 2)
        }

        @Test func drawingAShapeSelectsItAndGoesBackToSelecting() throws {
            model.tool = .shape(.ellipse)
            try drag((100, 740), (200, 800))
            #expect(model.selection == ["ellipse-1"] && model.tool == .select)
            #expect(model.shape("ellipse-1")?.rect == CGRect(x: 100, y: 740, width: 100, height: 60))
        }

        @Test func aTextBoxOpensAtOnceGrowsAndVanishesIfItStaysEmpty() throws {
            model.tool = .shape(.text)
            try press(x: 400, y: 740)
            #expect(model.editingID == "text-1")
            textView?.insertText("one\ntwo\nthree", replacementRange: NSRange(location: NSNotFound, length: 0))
            #expect((model.shape("text-1")?.height ?? 0) > 40)
            textView?.cancelOperation(nil)
            #expect(model.shape("text-1")?.text == "one\ntwo\nthree")
            model.tool = .shape(.text)
            try press(x: 700, y: 740)
            textView?.cancelOperation(nil)
            #expect(model.shapes.count { $0.kind == .text } == 2)
        }

        @Test func connectorLabelsCanBeEdited() throws {
            model.tool = .arrow
            try drag((100, 760), (500, 760))
            #expect(model.selection == ["connector-1"])
            try click(x: 250, y: 760)
            #expect(model.editingID == "connector-1")
            textView?.insertText("$x$", replacementRange: NSRange(location: NSNotFound, length: 0))
            #expect(model.session.drawing.object("connector-1")?.label.text == "$x$")
            #expect(abs((textView?.frame.midX ?? 0) - 300) < 1 && abs((textView?.frame.midY ?? 0) - 760) < 1)
        }

        // MARK: Keyboard and menus

        @Test func keysWorkOnTheSelection() throws {
            try press(x: 200, y: 660)
            try key("\u{F703}", code: 124)
            try key("\u{F701}", code: 125, .shift)
            #expect(model.shape("empty")?.x == 61 && model.shape("empty")?.y == 610)
            try key("H")
            #expect(model.editingID == "empty" && model.shape("empty")?.text == "H")
            textView?.cancelOperation(nil)
            try key("\u{7F}", code: 51)
            #expect(model.shape("empty") == nil && model.selection.isEmpty)
            try press(x: 100, y: 200)
            try key("\u{1B}", code: 53)
            #expect(model.selection.isEmpty)
        }

        @Test func pastingMakesCopiesOrText() throws {
            let shape = try #require(model.session.drawing.object("ols"))
            model.paste(Clipboard.text(for: [shape]))
            #expect(model.selection == ["rectangle-1"] && model.shape("rectangle-1")?.x == 60 && model.shape("rectangle-1")?.text == shape.label.text)
            model.paste("Some\ttext\n")
            #expect(model.selection == ["text-1"] && model.shape("text-1")?.text == "Some    text")
            let count = model.page.objects.count
            model.paste(" \n ")
            #expect(model.page.objects.count == count)
        }

        @Test func menuItemsAreOnlyThereWhenTheyWork() throws {
            #expect(!model.canPerform(.duplicate) && model.canPerform(.selectAll) && !model.canPerform(.align(.left)))
            model.perform(.selectAll)
            #expect(model.canPerform(.align(.left)) && model.canPerform(.group) && !model.canPerform(.ungroup))
            model.perform(.group)
            #expect(model.canPerform(.ungroup) && !model.canPerform(.align(.left)), "one group is one thing")
            for action in ObjectAction.order + ObjectAction.alignment + [.duplicate, .ungroup, .delete] { model.perform(action) }
            while model.session.canUndo { model.undo() }
            #expect(try model.page == DocumentModel.sample().page)
        }

        @Test func quickChangesInThePanelAreOneStep() throws {
            var time = Date(timeIntervalSince1970: 0)
            let model = try DocumentModel(session: DrawingSession(Array(DrawingText.file("x"))), preferences: CanvasPreferences(defaults: nil)) { time }
            for (width, pause) in [(2.0, 0.1), (3, 0.1), (4, 5)] {
                time += pause
                model.perform(model.page.changing(["a"]) { $0.stroke.width = width }, name: "width")
            }
            model.undo()
            #expect(model.shape("a")?.stroke.width == 3)
            model.undo()
            #expect(model.shape("a")?.stroke.width == 1.5 && !model.session.canUndo)
        }

        // MARK: Labels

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
            #expect(canvas.bounds == CGRect(x: -2340, y: -2000, width: 5520, height: 4820))
            #expect(canvas.frame.size == canvas.bounds.size)
            #expect(model.object(at: CGPoint(x: -250, y: 120), unit: 1, reach: 6)?.id == "a")
        }
    }

    @MainActor
    extension CanvasTests {
        @Test func aPolygonIsDrawnClickByClick() throws {
            model.tool = .polygon
            for (x, y) in [(700.0, 600.0), (900, 600), (800, 750)] { try press(x: x, y: y) }
            #expect(model.corners.count == 3 && !model.session.canUndo)
            try key("\u{7F}", code: 51)
            #expect(model.corners.count == 2, "Delete takes back a corner")
            try key("\u{1B}", code: 53)
            #expect(model.corners.isEmpty && model.tool == .polygon)
            for (x, y) in [(700.0, 600.0), (900, 600), (800, 750), (702, 603)] { try press(x: x, y: y) }
            let shape = try #require(model.shapes.last)
            #expect(shape.isClosed && shape.points.count == 3 && model.tool == .select)
            // Typing writes into it.
            try key("i")
            #expect(model.shape(shape.id)?.text == "i")
        }

        @Test func theNextSideFollowsThePointer() throws {
            model.tool = .polygon
            try press(x: 700, y: 600)
            try canvas.mouseMoved(with: event(.mouseMoved, 800, 650))
            #expect(model.preview?.corners.last == DrawingPoint(x: 800, y: 650) && model.corners.count == 1)
        }

        @Test func theMenuFollowsTheShortcutsFile() throws {
            let folder = try TemporaryFolder()
            let shortcuts = Shortcuts(url: folder.url.appending(path: "shortcuts.json"))
            try shortcuts.save(#"{"toolPolygon": "cmd+shift+p", "duplicate": "", "alignTop": "ctrl+alt+up"}"#)
            let menu = MainMenu.make()
            MainMenu.setShortcuts(shortcuts, in: menu)
            let items = menu.items.compactMap(\.submenu).flatMap(\.items)
            func item(_ title: String) throws -> NSMenuItem { try #require(items.first { $0.title == title }) }
            #expect(try item("Polygon").keyEquivalent == "p" && item("Polygon").keyEquivalentModifierMask == [.command, .shift])
            #expect(try item("Duplicate Selection").keyEquivalent == "")
            #expect(try item("Align Top").keyEquivalent == "\u{F700}" && item("Align Top").keyEquivalentModifierMask == [.control, .option])
            #expect(try item("Copy Format").keyEquivalent == "c" && item("Copy").keyEquivalent == "c")
        }

        @Test func aLetterIsACommandOrWritesIntoTheSelection() throws {
            try press(x: 1170, y: 10)
            try key("l")
            #expect(model.tool == .line)
            try key("s")
            #expect(model.tool == .select)
            try press(x: 200, y: 660)
            try key("l")
            #expect(model.shape("empty")?.text == "l" && model.tool == .select)
        }

        @Test func theContextMenuGroupsAndListsTheLayers() throws {
            model.addLayer()
            model.renameLayer(model.activeLayer.id, to: "Notes")
            let menu = try #require(canvas.menu(for: event(.rightMouseDown, 200, 660)))
            #expect(model.selection == ["empty"])
            #expect(menu.items.contains { $0.title == "Group" } && menu.items.contains { $0.title == "Ungroup" })
            let layers = try #require(menu.items.first { $0.title == "Move to Layer" }?.submenu)
            #expect(layers.items.map(\.title) == ["Notes", "Layer 1", "", "New Layer…"] && layers.items.prefix(2).map(\.state) == [.off, .on])
            #expect(["Merge", "Unmerge", "Export…"].allSatisfy { title in menu.items.contains { $0.title == title } })
        }

        @Test func returnEndsAnOpenPolygon() throws {
            model.tool = .polygon
            for (x, y) in [(700.0, 600.0), (900, 600)] { try press(x: x, y: y) }
            try key("\r", code: 36)
            #expect(model.shapes.last?.isClosed == false && model.shapes.last?.points.count == 2)
        }

        /// A form has no height of its own, so the window once showed nothing but its title.
        @Test func theSettingsHaveRoom() throws {
            let delegate = try #require(NSApp.delegate as? AppDelegate)
            let before = Set(NSApp.windows)
            delegate.showSettings(nil)
            let window = try #require(NSApp.windows.first { $0.title == "Settings" && !before.contains($0) || $0.title == "Settings" })
            defer { window.close() }
            #expect(window.frame.width >= 460 && window.frame.height > 400)
        }
    }
#endif
