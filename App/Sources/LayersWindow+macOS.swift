#if os(macOS)
    import AppKit
    import DevStyleKit
    import SwiftUI

    /// The list of layers of one drawing in a small window of its own.
    @MainActor
    final class LayersWindow: NSObject, NSWindowDelegate {
        let panel: NSPanel
        private let model: DocumentModel
        private weak var document: NSDocument?
        private weak var page: NSWindow?

        init(model: DocumentModel, document: NSDocument) {
            self.model = model
            self.document = document
            panel = NSPanel(
                contentRect: CGRect(x: 0, y: 0, width: 280, height: 320), styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered,
                defer: true,
            )
            super.init()
            let content = NSHostingController(rootView: LayersPanel(model: model).frame(minWidth: 220, minHeight: 180).devStyle(AppStyle.store, requested: nil))
            content.sizingOptions = [.minSize]
            panel.contentViewController = content
            panel.setContentSize(NSSize(width: 280, height: 320))
            panel.title = "Layers – \(document.displayName ?? "")"
            panel.isFloatingPanel = true
            // Keys stay with the page unless a name is being written.
            panel.becomesKeyOnlyIfNeeded = true
            panel.isReleasedWhenClosed = false
            panel.delegate = self
            NotificationCenter.default.addObserver(self, selector: #selector(showOrHide), name: NSWindow.didBecomeMainNotification, object: nil)
        }

        /// The list belongs to one drawing, so it hides while another tab of the same window is in front.
        @objc private func showOrHide(_ note: Notification) {
            guard model.layersPlace == .floating, let page, let window = note.object as? NSWindow else { return }
            if window === page { panel.orderFront(nil) } else if let tabs = page.tabGroup, tabs === window.tabGroup { panel.orderOut(nil) }
        }

        func show(beside window: NSWindow?) {
            page = window
            if let frame = window?.frame {
                let room = window?.screen?.visibleFrame ?? frame
                panel.setFrameOrigin(NSPoint(x: min(frame.maxX - 40, room.maxX - panel.frame.width), y: max(room.minY, frame.midY - panel.frame.height / 2)))
            }
            panel.orderFront(nil)
        }

        func windowWillClose(_: Notification) { if model.layersPlace == .floating { model.layersPlace = .hidden } }
        func windowWillReturnUndoManager(_: NSWindow) -> UndoManager? { document?.undoManager }
    }
#endif
