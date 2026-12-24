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
            // The drawings that were open come back on the next launch, also where macOS is set to close the windows of an app that quits.
            UserDefaults.standard.set(true, forKey: "NSQuitAlwaysKeepsWindows")
            let app = NSApplication.shared
            app.delegate = delegate
            app.run()
        }
    }

    @MainActor
    final class AppDelegate: NSObject, NSApplicationDelegate {
        private var settings: NSWindow?

        func applicationWillFinishLaunching(_: Notification) {
            // The first controller made becomes the shared one.
            _ = DocumentController()
            // Claude and other programs should soon see what was typed here.
            NSDocumentController.shared.autosavingDelay = 3
            NSApp.mainMenu = MainMenu.make()
            updateShortcuts()
        }

        /// Follows the shortcuts file from now on.
        private func updateShortcuts() {
            withObservationTracking {
                if let menu = NSApp.mainMenu { MainMenu.setShortcuts(in: menu) }
            } onChange: { Task { @MainActor in self.updateShortcuts() } }
        }

        func applicationSupportsSecureRestorableState(_: NSApplication) -> Bool { true }

        /// Changes are normally reported at once. This catches any that were missed while the app was in the background.
        func applicationDidBecomeActive(_: Notification) {
            for case let document as DrawingDocument in NSDocumentController.shared.documents { document.checkDisk() }
            Shortcuts.shared.load()
            FontLibrary.shared.load()
            ImageLibrary.shared.load()
        }

        /// The plus button beside the tabs. A new drawing opens as a tab.
        @objc func newWindowForTab(_: Any?) { NSDocumentController.shared.newDocument(nil) }

        @objc func showOpenPanel(_ sender: Any?) { NSDocumentController.shared.openDocument(sender) }

        @objc func showSettings(_: Any?) {
            if settings == nil {
                // A form has no height of its own.
                let form = SettingsForm(canEdit: true).frame(minWidth: 460, maxWidth: 460, minHeight: 320, maxHeight: .infinity)
                let window = NSWindow(contentViewController: NSHostingController(rootView: form.devStyle(AppStyle.store, requested: nil)))
                window.title = "Settings"
                window.styleMask = [.titled, .closable, .resizable]
                window.setContentSize(NSSize(width: 460, height: 640))
                window.isReleasedWhenClosed = false
                window.center()
                settings = window
            }
            settings?.makeKeyAndOrderFront(nil)
        }
    }
#endif
