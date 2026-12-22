import CoreGraphics
import Foundation

/// An SVG file as objects that can be edited: rectangles, ellipses, paths, lines, pictures and texts.
///
/// DevDraw has no gradients, filters, masks or clipping. Gradients become one colour and the others are left out, and `notes` says so.
public struct SVGDrawing: Sendable {
    /// How much room a label takes on one line, which only the text layout knows.
    public struct TextSize: Sendable {
        let width, height, baseline: Double

        public init(width: Double, height: Double, baseline: Double) {
            self.width = width
            self.height = height
            self.baseline = baseline
        }
    }

    /// From back to front, starting at 0, 0. Several objects are in one group.
    public let objects: [DrawingObject]
    /// What does not look as in the file, such as "gradients became plain colours".
    public let notes: [String]

    static let maxObjects = 3000

    /// Nil if the data is not an SVG file, has nothing in it that can be drawn, or has too many parts to edit them one by one.
    public init?(_ bytes: Data, measure: (ObjectLabel) -> TextSize? = { _ in nil }) {
        guard let root = SVGTree.root(of: bytes), let box = SVGPicture.box(of: root) else { return nil }
        let width = SVGPicture.length(root.attributes["width"]) ?? box.width
        let scale = min(width / box.width, 10000 / max(box.width, box.height))
        var builder = SVGBuilder(root)
        let start = CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: -box.minX, y: -box.minY)
        builder.addContent(of: root, builder.state(of: root, SVGBuilder.State(transform: start)))
        guard !builder.isTooLarge else { return nil }
        let objects = builder.objects(measure)
        guard !objects.isEmpty, objects.count <= Self.maxObjects else { return nil }
        self.objects = objects.count == 1 ? objects : objects.map { object in
            var object = object
            object.group = "group"
            return object
        }
        notes = builder.notes
    }
}
