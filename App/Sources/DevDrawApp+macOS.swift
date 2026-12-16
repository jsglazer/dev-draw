#if os(macOS)
    import AppKit
    import DevStyleKit
    import SwiftUI

    @main
    enum DevDrawApp {
        /// NSApplication does not keep its delegate.
        @MainActor private static let delegate = AppDelegate()

        @MainActor
        static func main() {
            let app = NSApplication.shared
            app.delegate = delegate
            app.run()
        }
    }

    @MainActor
    final class AppDelegate: NSObject, NSApplicationDelegate {
        private var settings: NSWindow?

        func applicationWillFinishLaunching(_: Notification) {
            // Claude and other programs should soon see what was typed here.
            NSDocumentController.shared.autosavingDelay = 3
            NSApp.mainMenu = MainMenu.make()
        }

        func applicationSupportsSecureRestorableState(_: NSApplication) -> Bool { true }

        /// Changes are normally reported at once. This catches any that were missed while the app was in the background.
        func applicationDidBecomeActive(_: Notification) {
            for case let document as DrawingDocument in NSDocumentController.shared.documents { document.checkDisk() }
        }

        @objc func showSettings(_: Any?) {
            if settings == nil {
                let form = Form { DSStyleSettingsSection(store: AppStyle.store, appName: "DevDraw") }.formStyle(.grouped).frame(width: 460)
                let window = NSWindow(contentViewController: NSHostingController(rootView: form.devStyle(AppStyle.store, requested: nil)))
                window.title = "Settings"
                window.styleMask = [.titled, .closable]
                window.isReleasedWhenClosed = false
                window.center()
                settings = window
            }
            settings?.makeKeyAndOrderFront(nil)
        }
    }

    /// The menu bar. Commands go to the first object in the responder chain that handles them: the label, the document or the app.
    @MainActor
    enum MainMenu {
        static func make() -> NSMenu {
            let menu = NSMenu()
            for submenu in [app, file, edit, arrange, view, window, help] {
                let item = NSMenuItem()
                item.submenu = submenu()
                menu.addItem(item)
            }
            return menu
        }

        private static func item(
            _ title: String, _ action: String, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command,
        ) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: Selector((action)), keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            return item
        }

        private static func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let menu = NSMenu(title: title)
            menu.items = items
            return menu
        }

        private static func submenu(_ menu: NSMenu) -> NSMenuItem {
            let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
            item.submenu = menu
            return item
        }

        private static func app() -> NSMenu {
            let services = NSMenu(title: "Services")
            NSApp.servicesMenu = services
            return menu("DevDraw", [
                item("About DevDraw", "orderFrontStandardAboutPanel:"),
                .separator(),
                item("Settings…", "showSettings:", ","),
                .separator(),
                submenu(services),
                .separator(),
                item("Hide DevDraw", "hide:", "h"),
                item("Hide Others", "hideOtherApplications:", "h", [.command, .option]),
                item("Show All", "unhideAllApplications:"),
                .separator(),
                item("Quit DevDraw", "terminate:", "q"),
            ])
        }

        /// AppKit adds Open Recent by itself.
        private static func file() -> NSMenu {
            menu("File", [
                item("New", "newDocument:", "n"),
                item("Open…", "openDocument:", "o"),
                .separator(),
                item("Close", "performClose:", "w"),
                item("Save…", "saveDocument:", "s"),
                item("Duplicate", "duplicateDocument:", "s", [.command, .shift]),
                item("Rename…", "renameDocument:"),
                item("Move To…", "moveDocument:"),
                .separator(),
                item("Export…", "exportDrawing:", "e", [.command, .shift]),
            ])
        }

        private static func edit() -> NSMenu {
            menu("Edit", [
                item("Undo", "undo:", "z"),
                item("Redo", "redo:", "z", [.command, .shift]),
                .separator(),
                item("Cut", "cut:", "x"),
                item("Copy", "copy:", "c"),
                item("Paste", "paste:", "v"),
                item("Delete", "delete:"),
                item("Select All", "selectAll:", "a"),
                .separator(),
                item(.duplicate, "d"),
            ])
        }

        /// An action that the document carries out on the selected objects.
        private static func item(_ action: ObjectAction, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = NSMenuItem(title: action.title, action: #selector(DrawingDocument.performObjectAction(_:)), keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.representedObject = action
            return item
        }

        private static func arrange() -> NSMenu {
            let keys: [ObjectAction: (String, NSEvent.ModifierFlags)] = [
                .group: ("g", .command), .ungroup: ("g", [.command, .shift]),
                .layer(.front): ("]", [.command, .shift]), .layer(.forward): ("]", .command),
                .layer(.backward): ("[", .command), .layer(.back): ("[", [.command, .shift]),
            ]
            func items(_ actions: [ObjectAction]) -> [NSMenuItem] { actions.map { item($0, keys[$0]?.0 ?? "", keys[$0]?.1 ?? .command) } }
            return menu("Arrange", items(ObjectAction.order) + [.separator()] + items(ObjectAction.alignment) + [.separator()] + items(ObjectAction.grouping))
        }

        /// What a right click on the page shows.
        static func objectMenu() -> NSMenu {
            let lists = [ObjectAction.editing, ObjectAction.order, ObjectAction.grouping]
            return menu("", Array(lists.map { $0.map { item($0) } }.joined(separator: [.separator()])))
        }

        private static func view() -> NSMenu {
            let style = NSHostingMenu(rootView: DSStyleProfileMenu(store: AppStyle.store))
            let items = menu("View", [
                item("Actual Size", "zoomToActualSize:", "0"),
                item("Zoom In", "zoomIn:", "="),
                item("Zoom Out", "zoomOut:", "-"),
                .separator(),
                item("Linked Data", "showData:", "l", [.command, .option]),
                item("Reload Data", "reloadData:", "r"),
                .separator(),
            ])
            for entry in style.items {
                style.removeItem(entry)
                items.addItem(entry)
            }
            items.addItem(.separator())
            items.addItem(item("Enter Full Screen", "toggleFullScreen:", "f", [.command, .control]))
            return items
        }

        private static func window() -> NSMenu {
            let window = menu(
                "Window",
                [item("Minimize", "performMiniaturize:", "m"), item("Zoom", "performZoom:"), .separator(), item("Bring All to Front", "arrangeInFront:")],
            )
            NSApp.windowsMenu = window
            return window
        }

        private static func help() -> NSMenu {
            let help = NSMenu(title: "Help")
            NSApp.helpMenu = help
            return help
        }
    }
#endif
