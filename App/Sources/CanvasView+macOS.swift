#if os(macOS)
    import AppKit
    import DevDrawCore
    import DevDrawRender
    import SwiftUI
    import UniformTypeIdentifiers

    /// The page on the Mac. The scroll view around it does the zooming, so the page and the text view always work at 100%.
    final class CanvasView: NSView, NSMenuItemValidation {
        private let model: DocumentModel
        private var textView: LabelTextView?
        var accent = NSColor.controlAccentColor { didSet { if accent != oldValue { needsDisplay = true } } }

        /// How near to a line or handle a click must be, in points of the screen.
        private static let reach = 6.0

        init(model: DocumentModel) {
            self.model = model
            super.init(frame: .zero)
            model.visibleRect = { [weak self] in self.flatMap { $0.enclosingScrollView == nil ? nil : $0.visibleRect } }
            model.isComposing = { [weak self] in self?.textView?.isComposing == true }
            model.insertIntoLabel = { [weak self] text in
                self?.updateVisibleCenter()
                return self?.textView?.insert(text) == true
            }
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
            registerForDraggedTypes([.string, .fileURL, .png, .tiff, NSPasteboard.PasteboardType(UTType.svg.identifier)])
            fitToPage()
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { nil }

        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }

        /// The size of one point of the screen on the page.
        private var unit: CGFloat { 1 / (enclosingScrollView?.magnification ?? 1) }

        override func draw(_: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            model.renderer.draw(model.shownPage, grid: model.preferences.grid, editing: editedLabel(model.editingID, textView), in: context)
            CanvasOverlay(model: model, accent: accent.cgColor, unit: unit, handleSize: 8).draw(in: context)
        }

        override var undoManager: UndoManager? { (model.host as? NSDocument)?.undoManager }

        /// Makes the view as large as the page. Its own coordinates are those of the page, which may start left of or above zero.
        private func fitToPage() {
            let area = model.page.area
            let bounds = CGRect(x: area.x, y: area.y, width: area.width, height: area.height)
            guard bounds != self.bounds else { return }
            let visible = visibleRect.origin
            setFrameSize(bounds.size)
            setBoundsOrigin(bounds.origin)
            // The sheet can grow to the left or upwards. What is on screen stays where it is.
            if enclosingScrollView != nil { scroll(visible) }
        }

        func modelDidChange() {
            // Undo, or a new version of the file, can end editing.
            if model.editingID == nil, textView != nil { removeTextView() }
            textView?.editor.setVariables(model.variables)
            fitToPage()
            if model.page.paper != shownPaper { showHome() }
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
        }

        private var shownPaper: Paper?

        /// The page's corner goes to the corner of the window, or a page that is smaller than the window to its middle.
        func showHome() {
            shownPaper = model.page.paper
            guard let scroll = enclosingScrollView else { return }
            let home = model.page.home, size = scroll.contentView.bounds.size
            func start(_ origin: Double, _ length: Double, _ room: Double) -> Double { room > length ? origin - (room - length) / 2 : origin }
            self.scroll(CGPoint(x: start(home.x, home.width, size.width), y: model.page.paper == nil ? home.y : start(home.y, home.height, size.height)))
        }

        // MARK: Mouse

        override func mouseMoved(with event: NSEvent) {
            super.mouseMoved(with: event)
            guard model.tool == .polygon else { return }
            model.hover(at: point(event), unit: unit, reach: Self.reach, modifiers: modifiers(event))
            needsDisplay = true
        }

        private func modifiers(_ event: NSEvent) -> CanvasDrag.Modifiers {
            var modifiers: CanvasDrag.Modifiers = []
            if event.modifierFlags.contains(.shift) { modifiers.insert(.constrain) }
            if event.modifierFlags.contains(.command) { modifiers.insert(.free) }
            return modifiers
        }

        private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

        override func acceptsFirstMouse(for _: NSEvent?) -> Bool { false }

        override func mouseDown(with event: NSEvent) {
            let point = point(event)
            endEditing()
            window?.makeFirstResponder(self)
            if event.clickCount == 2, model.tool == .select, let object = model.object(at: point, unit: unit, reach: Self.reach), beginEditing(object) {
                placeCursor(with: event)
                return
            }
            model.press(at: point, unit: unit, reach: Self.reach, modifiers: modifiers(event))
        }

        override func mouseDragged(with event: NSEvent) {
            autoscroll(with: event)
            model.move(to: point(event), modifiers: modifiers(event))
            needsDisplay = true
        }

        override func mouseUp(with event: NSEvent) {
            let created = model.release(at: point(event), modifiers: modifiers(event))
            modelDidChange()
            if let created, let object = model.session.drawing.object(created) { beginEditing(object) }
        }

        /// Changes the effect of a drag as soon as Shift or Command is pressed.
        override func flagsChanged(with event: NSEvent) {
            if model.preview != nil, let window {
                model.move(to: convert(window.mouseLocationOutsideOfEventStream, from: nil), modifiers: modifiers(event))
                needsDisplay = true
            }
            super.flagsChanged(with: event)
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            endEditing()
            if let object = model.object(at: point(event), unit: unit, reach: Self.reach) {
                if !model.selection.contains(object.id) { model.select(model.page.expanded([object.id])) }
            } else {
                model.select([])
            }
            return MainMenu.objectMenu(for: model)
        }

        override func resetCursorRects() {
            if model.tool != .select, model.tool != .nodes { addCursorRect(visibleRect, cursor: .crosshair) }
        }

        // MARK: Pictures from the library and other apps

        private func draggedItems(_ info: any NSDraggingInfo) -> [ImageLibrary.Item] {
            info.draggingPasteboard.string(forType: .string).map { DocumentModel.draggedItems($0) } ?? []
        }

        override func draggingEntered(_ info: any NSDraggingInfo) -> NSDragOperation {
            !draggedItems(info).isEmpty || !SystemClipboard.pictureFiles(on: info.draggingPasteboard).isEmpty || Self.hasPicture(info) ? .copy : []
        }

        /// A picture that is not a file, such as one dragged from a web page. A file of another kind has only its icon as a picture.
        private static func hasPicture(_ info: any NSDraggingInfo) -> Bool {
            let pasteboard = info.draggingPasteboard
            return pasteboard.availableType(from: [.fileURL]) == nil && pasteboard.availableType(from: pictureTypes) != nil
        }

        private static let pictureTypes: [NSPasteboard.PasteboardType] = [NSPasteboard.PasteboardType(UTType.svg.identifier), .png, .tiff]

        override func draggingUpdated(_ info: any NSDraggingInfo) -> NSDragOperation { draggingEntered(info) }

        override func performDragOperation(_ info: any NSDraggingInfo) -> Bool {
            let point = convert(info.draggingLocation, from: nil), pasteboard = info.draggingPasteboard
            let items = draggedItems(info), files = SystemClipboard.pictureFiles(on: pasteboard)
            let data = items.isEmpty && files.isEmpty && Self.hasPicture(info) ? pasteboard.availableType(from: Self.pictureTypes)
                .flatMap(pasteboard.data) : nil
            guard !items.isEmpty || !files.isEmpty || data != nil else { return false }
            endEditing()
            window?.makeFirstResponder(self)
            Task {
                if !items.isEmpty {
                    await model.insert(items, at: point)
                } else if let data {
                    await model.importPictures([("Picture", data)], at: point)
                } else {
                    await model.importPictures(files, at: point)
                }
            }
            return true
        }

        // MARK: Keyboard and menu

        override func keyDown(with event: NSEvent) {
            switch event.specialKey {
            case .delete?, .backspace?, .deleteForward?: if model.corners.isEmpty { model.perform(.delete) } else { model.undo() }
            case .leftArrow?, .rightArrow?, .upArrow?, .downArrow?: nudge(event)
            case .carriageReturn?, .enter?: if model.corners.isEmpty { editSelected() } else { model.finishPolygon() }
            default:
                if event.keyCode == 53 { return escape() }
                // Typing on a selected shape writes into it.
                let isText = event.modifierFlags.isDisjoint(with: [.command, .control, .function])
                    && event.characters?.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value != 0x7F } == true
                if isText, editSelected() { textView?.keyDown(with: event) } else if !plainKey(event) { super.keyDown(with: event) }
            }
        }

        /// Single letters are commands while nothing is selected.
        private func plainKey(_ event: NSEvent) -> Bool {
            guard !event.isARepeat, event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift, .function]),
                  let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
            return model.performPlainKey(key)
        }

        private func nudge(_ event: NSEvent) {
            let step = event.modifierFlags.contains(.shift) ? 10.0 : 1
            switch event.specialKey {
            case .leftArrow?: model.nudge(x: -step, y: 0)
            case .rightArrow?: model.nudge(x: step, y: 0)
            case .upArrow?: model.nudge(x: 0, y: -step)
            default: model.nudge(x: 0, y: step)
            }
        }

        private func escape() {
            if !model.corners.isEmpty { return model.dropPolygon() }
            if model.tool == .select, model.preview != nil { return model.cancelDrag() }
            if model.tool != .select { model.tool = .select } else { model.select([]) }
        }

        @discardableResult
        private func editSelected() -> Bool {
            guard model.selection.count == 1, let object = model.selection.first.flatMap(model.session.drawing.object),
                  beginEditing(object) else { return false }
            textView?.setSelectedRange(NSRange(location: textView?.string.utf16.count ?? 0, length: 0))
            return true
        }

        @objc func copy(_: Any?) { model.perform(.copy) }
        @objc func cut(_: Any?) { model.perform(.cut) }
        @objc func paste(_: Any?) { updateVisibleCenter(); model.perform(.paste) }
        @objc func delete(_: Any?) { model.perform(.delete) }
        override func selectAll(_: Any?) { model.perform(.selectAll) }

        func validateMenuItem(_ item: NSMenuItem) -> Bool {
            let actions: [Selector: ObjectAction] = [
                #selector(copy(_:)): .copy, #selector(cut(_:)): .cut, #selector(paste(_:)): .paste, #selector(delete(_:)): .delete,
                #selector(selectAll(_:)): .selectAll,
            ]
            return item.action.flatMap { actions[$0] }.map(model.canPerform) ?? true
        }

        func updateVisibleCenter() { model.visibleCenter = CGPoint(x: visibleRect.midX, y: visibleRect.midY) }

        // MARK: Labels

        /// The same click that opens a label places the cursor. Inside a turned shape the text has moved, so there the cursor goes to the end.
        private func placeCursor(with event: NSEvent) {
            guard let textView, let id = model.editingID, let object = model.session.drawing.object(id) else { return }
            let click = NSEvent.mouseEvent(
                with: .leftMouseDown, location: event.locationInWindow, modifierFlags: [], timestamp: event.timestamp, windowNumber: event.windowNumber,
                context: nil, eventNumber: event.eventNumber, clickCount: 1, pressure: event.pressure,
            )
            if LabelSpot(object, on: model.page)?.isTurned == false, let click {
                textView.mouseDown(with: click)
            } else {
                textView.setSelectedRange(NSRange(location: .max, length: 0))
            }
        }

        @discardableResult
        private func beginEditing(_ object: DrawingObject) -> Bool {
            guard let spot = LabelSpot(object, on: model.page),
                  let editor = try? LabelEditor(source: spot.label.text, variables: model.variables, style: spot.label.style, width: spot.width)
            else { return false }
            let view = LabelTextView(editor: editor, cursorColor: .black)
            view.onFinish = { [weak self] in self?.endEditing() }
            view.documentUndoManager = undoManager
            editor.onChange = { [weak self] in self?.labelDidChange(spot) }
            textView = view
            model.beginEditing(spot.id)
            view.frame = spot.frame(height: editor.geometry.height)
            addSubview(view)
            window?.makeFirstResponder(view)
            needsDisplay = true
            return true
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

        private func labelDidChange(_ spot: LabelSpot) {
            guard let editor = textView?.editor else { return }
            let height = editor.geometry.height
            model.setText(editor.session.source, height: height, of: spot.id)
            textView?.frame = spot.frame(height: height)
            needsDisplay = true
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
        let accent: NSColor

        func makeCoordinator() -> Coordinator { Coordinator(zoom: $zoom) }

        func makeNSView(context: Context) -> NSScrollView {
            let scroll = NSScrollView()
            let clip = CenteringClipView()
            clip.drawsBackground = false
            scroll.contentView = clip
            let canvas = CanvasView(model: model)
            scroll.documentView = canvas
            scroll.hasVerticalScroller = true
            scroll.hasHorizontalScroller = true
            scroll.allowsMagnification = true
            scroll.minMagnification = ZoomRange.minimum
            scroll.maxMagnification = ZoomRange.maximum
            context.coordinator.observe(scroll)
            // Keys such as Delete and the arrows go to the page from the start.
            Task { @MainActor in
                canvas.showHome()
                if let window = canvas.window, window.firstResponder === window { window.makeFirstResponder(canvas) }
            }
            return scroll
        }

        func updateNSView(_ scroll: NSScrollView, context _: Context) {
            // An infinite canvas has no edge, even where the window shows more than can be scrolled to.
            scroll.backgroundColor = model.page.paper == nil ? .white : background
            guard let canvas = scroll.documentView as? CanvasView else { return }
            // Redraw when any of these changes.
            _ = (model.session.drawing, model.editingID, model.selection, model.preview, model.tool, model.preferences.grid, model.data.errors, model.corners,
                 FontLibrary.shared.version)
            canvas.accent = accent
            canvas.modelDidChange()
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
                guard let scroll = note.object as? NSScrollView else { return }
                zoom.wrappedValue = scroll.magnification
                scroll.documentView?.needsDisplay = true // Handles keep their size on screen.
            }
        }
    }
#endif
