#if os(macOS)
    import AppKit

    /// AppKit keeps the list of recent files between launches, but it shows 10 of them.
    /// Making one of these before anything asks for `NSDocumentController.shared` makes it the shared one.
    final class DocumentController: NSDocumentController {
        /// AppKit asks from a background queue.
        override nonisolated var maximumRecentDocumentCount: Int { 15 }
    }

    /// The Open Recent menu. The one AppKit adds to a menu built in code stays empty after a relaunch until another file is opened, so this one reads the list
    /// each time it opens.
    @MainActor
    final class RecentMenu: NSObject, NSMenuDelegate {
        /// NSMenu does not keep its delegate.
        static let shared = RecentMenu()

        static func make() -> NSMenu {
            let menu = NSMenu(title: "Open Recent")
            menu.delegate = shared
            shared.menuNeedsUpdate(menu)
            return menu
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            let controller = NSDocumentController.shared
            let urls = Array(controller.recentDocumentURLs.prefix(controller.maximumRecentDocumentCount))
            let files = zip(urls, Self.titles(for: urls)).map { url, title in
                let item = NSMenuItem(title: title, action: #selector(open), keyEquivalent: "")
                item.target = self
                item.representedObject = url
                let icon = NSWorkspace.shared.icon(forFile: url.path)
                icon.size = NSSize(width: 16, height: 16)
                item.image = icon
                return item
            }
            let clear = NSMenuItem(title: "Clear Menu", action: #selector(NSDocumentController.clearRecentDocuments), keyEquivalent: "")
            menu.items = files + (files.isEmpty ? [] : [.separator()]) + [clear]
        }

        /// The file names, with the folder added where two files share a name.
        static func titles(for urls: [URL]) -> [String] {
            let counts = Dictionary(urls.map { ($0.lastPathComponent, 1) }, uniquingKeysWith: +)
            return urls.map { url in
                let name = url.lastPathComponent
                return counts[name] == 1 ? name : "\(name) — \(url.deletingLastPathComponent().lastPathComponent)"
            }
        }

        @objc private func open(_ item: NSMenuItem) {
            guard let url = item.representedObject as? URL else { return }
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                if let error { NSDocumentController.shared.presentError(error) }
            }
        }
    }
#endif
