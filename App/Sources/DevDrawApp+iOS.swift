#if os(iOS)
    import DevDrawCore
    import DevStyleKit
    import SwiftUI
    import UIKit
    import UniformTypeIdentifiers

    @main
    final class AppDelegate: UIResponder, UIApplicationDelegate {
        /// iOS remembers the scene of an installed app, with its delegate. Version 1.0.1 had SwiftUI's, which would leave the screen black after an update.
        /// Closing the app in the app switcher makes iOS forget it, but nobody should have to know that.
        func application(_: UIApplication, didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
            NotificationCenter.default.addObserver(self, selector: #selector(sceneWillConnect), name: UIScene.willConnectNotification, object: nil)
            return true
        }

        @objc private func sceneWillConnect(_ notification: Notification) {
            guard let scene = notification.object as? UIWindowScene, !(scene.delegate is SceneDelegate) else { return }
            let delegate = SceneDelegate()
            scene.delegate = delegate
            delegate.show(in: scene)
        }
    }

    final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
        var window: UIWindow?
        private let browser = DrawingBrowser()

        func scene(_ scene: UIScene, willConnectTo _: UISceneSession, options: UIScene.ConnectionOptions) {
            guard let scene = scene as? UIWindowScene else { return }
            show(in: scene)
            open(options.urlContexts)
        }

        func show(in scene: UIWindowScene) {
            let window = UIWindow(windowScene: scene)
            window.rootViewController = browser
            window.makeKeyAndVisible()
            self.window = window
        }

        func scene(_: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) { open(contexts) }

        /// Changes are normally reported at once. This catches any that were missed while the app was in the background.
        func sceneWillEnterForeground(_: UIScene) {
            browser.drawing?.checkDisk()
            Shortcuts.shared.load()
            FontLibrary.shared.load()
            ImageLibrary.shared.load()
        }

        private func open(_ contexts: Set<UIOpenURLContext>) {
            guard let url = contexts.first?.url else { return }
            browser.revealDocument(at: url, importIfNeeded: true) { [weak self] found, _ in
                if let found { self?.browser.open(found) }
            }
        }
    }

    extension UTType {
        static let drawing = UTType(exportedAs: "com.jsglazer.dev-draw.drawing")
    }

    /// The system's file browser, which is the app's first screen, and the drawing that is open on top of it.
    final class DrawingBrowser: UIDocumentBrowserViewController, @preconcurrency UIDocumentBrowserViewControllerDelegate {
        private(set) var drawing: DrawingDocument?
        /// Identifies the file of a new drawing while the browser moves it to the folder that the user is in.
        private var newFile: FileNumber?

        init() {
            super.init(forOpening: [.drawing])
            delegate = self
            // iPhone is for viewing only.
            allowsDocumentCreation = UIDevice.current.userInterfaceIdiom == .pad
            allowsPickingMultipleItems = false
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { nil }

        func documentBrowser(_: UIDocumentBrowserViewController, didPickDocumentsAt urls: [URL]) { urls.first.map(open) }
        func documentBrowser(_: UIDocumentBrowserViewController, didImportDocumentAt _: URL, toDestinationURL url: URL) { open(url) }

        /// iOS sometimes reports a failure although it has moved the new file into place, because it looks the file up before it has been indexed.
        /// Moving keeps the file's number, so the file can still be recognised.
        func documentBrowser(_: UIDocumentBrowserViewController, failedToImportDocumentAt source: URL, error: (any Error)?) {
            guard let newFile, !FileManager.default.fileExists(atPath: source.path) else { return show(error ?? CocoaError(.fileWriteUnknown)) }
            let files = try? FileManager.default.contentsOfDirectory(at: .documentsDirectory, includingPropertiesForKeys: nil)
            if let url = files?.first(where: { Self.number(of: $0) == newFile }) { open(url) } else { show(DrawingError.createdElsewhere) }
        }

        private typealias FileNumber = UInt64

        private static func number(of url: URL) -> FileNumber? {
            (try? FileManager.default.attributesOfItem(atPath: url.path))?[.systemFileNumber] as? FileNumber
        }

        func documentBrowser(
            _: UIDocumentBrowserViewController,
            didRequestDocumentCreationWithHandler importHandler: @escaping (URL?, UIDocumentBrowserViewController.ImportMode) -> Void,
        ) {
            do {
                let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let url = folder.appending(path: "Drawing.devdraw")
                try Data(DrawingWriter.write(DocumentModel.newSession().drawing)).write(to: url)
                newFile = Self.number(of: url)
                importHandler(url, .move)
            } catch {
                importHandler(nil, .none)
                show(error)
            }
        }

        func open(_ url: URL) {
            Task {
                guard await closeDrawing() else { return }
                let document = DrawingDocument(fileURL: url)
                guard await document.openFile(), let model = document.model else { return show(document.lastError ?? CocoaError(.fileReadUnknown)) }
                drawing = document
                model.note("Open “\(document.drawingName)”")
                let screen = DocumentScreen(model: model) { Task { await self.closeDrawing() } }
                let controller = UIHostingController(rootView: screen.devStyle(AppStyle.store, requested: nil))
                controller.modalPresentationStyle = .fullScreen
                present(controller, animated: true)
            }
        }

        /// Saves and closes the drawing. Returns false if it stays open.
        ///
        /// While there are two versions to choose from, the user must say that their own may be dropped.
        @discardableResult
        private func closeDrawing() async -> Bool {
            guard let document = drawing else { return true }
            document.model?.endEditing()
            if let session = document.model?.session, session.problem != nil, session.hasUnsavedChanges {
                guard await confirmDiscarding() else { return false }
                document.updateChangeCount(.cleared)
            }
            guard await document.closeFile() else {
                // The drawing stays open, with a notice about what is wrong.
                show(document.lastError ?? DrawingError.saveBlocked)
                return false
            }
            drawing = nil
            await withCheckedContinuation { continuation in dismiss(animated: true) { continuation.resume() } }
            return true
        }

        private func confirmDiscarding() async -> Bool {
            await withCheckedContinuation { continuation in
                let question = UIAlertController(
                    title: "Close without saving?", message: "Your changes are not saved, because the file was changed or deleted by someone else.",
                    preferredStyle: .alert,
                )
                question.addAction(UIAlertAction(title: "Keep Open", style: .cancel) { _ in continuation.resume(returning: false) })
                question.addAction(UIAlertAction(title: "Discard My Changes", style: .destructive) { _ in continuation.resume(returning: true) })
                (presentedViewController ?? self).present(question, animated: true)
            }
        }

        private func show(_ error: any Error) {
            let reason = (error as? any LocalizedError)?.recoverySuggestion
            let alert = UIAlertController(title: error.localizedDescription, message: reason, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            (presentedViewController ?? self).present(alert, animated: true)
        }
    }
#endif
