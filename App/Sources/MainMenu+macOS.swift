#if os(macOS)
    import AppKit
    import DevDrawCore
    import DevStyleKit
    import SwiftUI

    /// The menu bar. Commands go to the first object in the responder chain that handles them: the label, the document or the app.
    @MainActor
    enum MainMenu {
        static func make() -> NSMenu {
            let menu = NSMenu()
            for submenu in [app, file, edit, arrange, tools, view, window, help] {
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

        private static func file() -> NSMenu {
            menu("File", [
                item("New", "newDocument:", "n"),
                // Not `openDocument:`, or AppKit adds an Open Recent of its own beside this one.
                item("Open…", "showOpenPanel:", "o"),
                submenu(RecentMenu.make()),
                .separator(),
                item("Close", "performClose:", "w"),
                item("Save…", "saveDocument:", "s"),
                item("Duplicate", "duplicateDocument:", "s", [.command, .shift]),
                item("Rename…", "renameDocument:"),
                item("Move To…", "moveDocument:"),
                .separator(),
                item(.importPictures),
                item(.export),
                item(.print),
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
                item(.object(.duplicate)), item(.object(.copyFormat)), item(.object(.pasteFormat)),
            ])
        }

        /// A command that the document carries out. `setShortcuts` gives it its shortcut.
        private static func item(_ command: AppCommand) -> NSMenuItem {
            let item = NSMenuItem(title: command.entry?.title ?? "", action: #selector(DrawingDocument.performCommand), keyEquivalent: "")
            item.representedObject = command
            return item
        }

        private static func items(_ actions: [ObjectAction]) -> [NSMenuItem] {
            actions.map { action in
                let item = item(.object(action))
                item.title = action.title
                return item
            }
        }

        /// Gives each command the shortcut it has now.
        static func setShortcuts(_ shortcuts: Shortcuts = .shared, in menu: NSMenu) {
            for item in menu.items {
                if let submenu = item.submenu { setShortcuts(shortcuts, in: submenu) }
                guard let command = item.representedObject as? AppCommand else { continue }
                let shortcut = shortcuts[command]
                item.keyEquivalent = shortcut?.keyEquivalent ?? ""
                item.keyEquivalentModifierMask = shortcut?.flags ?? []
            }
        }

        private static func arrange() -> NSMenu {
            let layers = NSMenu(title: "Move to Layer")
            layers.delegate = layerList
            return menu(
                "Arrange",
                items(ObjectAction.order) + [submenu(layers), .separator()] + items(ObjectAction.alignment) + [.separator()] + items(ObjectAction.grouping),
            )
        }

        private static func tools() -> NSMenu {
            menu("Tools", AppCommand.all.filter { if case .tool = $0.command { true } else { false } }.map { item($0.command) } + [
                .separator(), item(.nextShape), item(.look),
            ])
        }

        /// The layers to move the selection to, and a new one.
        fileprivate static func layerItems(for model: DocumentModel) -> [NSMenuItem] {
            model.layerChoices.map { choice in
                let item = item(.object(.moveToLayer(choice.layer.id)))
                item.title = choice.layer.name
                item.state = choice.isOn ? .on : .off
                return item
            } + [.separator()] + items([.moveToNewLayer])
        }

        /// NSMenu does not keep its delegate.
        private static let layerList = LayerList()

        /// What a right click on the page shows.
        static func objectMenu(for model: DocumentModel) -> NSMenu {
            let lists = [
                items(ObjectAction.editing), items(ObjectAction.grouping) + [submenu(menu("Move to Layer", layerItems(for: model)))],
                items(ObjectAction.format), items(ObjectAction.order), items(ObjectAction.output),
            ]
            // Each separator is an item of its own: AppKit refuses one that is in a menu already.
            return menu("", Array(lists.enumerated().map { ($0.offset == 0 ? [] : [.separator()]) + $0.element }.joined()))
        }

        private static func view() -> NSMenu {
            let style = NSHostingMenu(rootView: DSStyleProfileMenu(store: AppStyle.store))
            let items = menu("View", [
                item(.actualSize), item(.zoomIn), item(.zoomOut),
                .separator(),
                item(.toggleGrid),
                .separator(),
                item(.showInspector), item(.showLayers), item(.floatLayers), item(.newLayer), item(.showLibrary),
                .separator(),
                item(.showData), item(.linkData), item(.reloadData),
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

    /// Fills the list of layers in the menu bar when it opens, for the drawing in front.
    @MainActor
    final class LayerList: NSObject, NSMenuDelegate {
        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.items = (NSDocumentController.shared.currentDocument as? DrawingDocument)?.model.map(MainMenu.layerItems) ?? []
        }
    }

    extension KeyShortcut {
        /// The key as AppKit names it.
        var keyEquivalent: String {
            let names = ["return": "\r", "delete": "\u{8}", "space": " ", "tab": "\t", "plus": "+"]
            let functions = ["up": NSUpArrowFunctionKey, "down": NSDownArrowFunctionKey, "left": NSLeftArrowFunctionKey, "right": NSRightArrowFunctionKey]
            let number = key.count > 1 && key.hasPrefix("f") ? Int(key.dropFirst()).map { NSF1FunctionKey + $0 - 1 } : nil
            if let code = functions[key] ?? number, let scalar = Unicode.Scalar(UInt32(code)) { return String(Character(scalar)) }
            return names[key] ?? key
        }

        var flags: NSEvent.ModifierFlags {
            var flags: NSEvent.ModifierFlags = []
            if modifiers.contains(.command) { flags.insert(.command) }
            if modifiers.contains(.shift) { flags.insert(.shift) }
            if modifiers.contains(.option) { flags.insert(.option) }
            if modifiers.contains(.control) { flags.insert(.control) }
            return flags
        }
    }
#endif
