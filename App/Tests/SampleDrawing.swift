import CoreGraphics
@testable import DevDraw
import DevDrawCore
import Foundation

/// The sample drawing of the documentation, as the canvas tests use it.
extension DocumentModel {
    static func sample() throws -> DocumentModel {
        guard let url = Bundle(for: TemporaryFolder.self).url(forResource: "sample", withExtension: "devdraw") else { throw CocoaError(.fileNoSuchFile) }
        let preferences = CanvasPreferences(defaults: nil)
        (preferences.usesGrid, preferences.snapsToShapes) = (false, false)
        return try DocumentModel(session: DrawingSession(Array(Data(contentsOf: url))), preferences: preferences)
    }

    var shapes: [DrawingShape] {
        page.objects.compactMap { if case let .shape(shape) = $0 { shape } else { nil } }
    }
}

extension DrawingShape {
    var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
    var text: String { label.text }

    func origin(textHeight: Double) -> CGPoint {
        let origin = textOrigin(height: textHeight)
        return CGPoint(x: origin.x, y: origin.y)
    }
}

/// Small drawings as file contents.
enum DrawingText {
    static func file(_ text: String, x: Int = 100) -> Data {
        // One object per line of a file is long.
        // swiftlint:disable:next line_length
        Data(#"{"format": "devdraw", "version": 1, "pages": [{"id": "p", "objects": [{"id": "a", "type": "rectangle", "x": \#(x), "y": 100, "width": 200, "height": 80, "text": "\#(text)"}, {"id": "b", "type": "text", "x": 400, "y": 100, "width": 200, "height": 80, "text": "other"}]}]}"#
            .utf8)
    }
}

/// A new temporary folder that is removed at the end of the test.
final class TemporaryFolder {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appending(path: "devdraw-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    var names: [String] { (try? FileManager.default.contentsOfDirectory(atPath: url.path).sorted()) ?? [] }
}

/// Waits for something that another process or queue does. Returns false if it does not happen in time.
@MainActor
func eventually(within seconds: Double = 10, _ condition: () -> Bool) async -> Bool {
    let end = ContinuousClock.now + .seconds(seconds)
    while ContinuousClock.now < end {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
}

/// Holds the file for reading from another thread, the way another app does, and changes it just before letting go.
///
/// A save that checks the file before it has the file to itself would miss that change.
func holdThenChange(_ url: URL, to data: Data) async {
    await withCheckedContinuation { isHolding in
        Thread.detachNewThread {
            NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: nil) { url in
                isHolding.resume()
                Thread.sleep(forTimeInterval: 0.5)
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}
