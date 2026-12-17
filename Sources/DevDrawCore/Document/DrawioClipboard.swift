import Foundation

/// What draw.io puts on the clipboard: an `<mxGraphModel>`, usually percent-encoded. Its pictures and texts become DevDraw objects.
///
/// Only pictures (`shape=image` with an embedded PNG, JPEG or GIF) and text boxes (`text;…`) come over. The label of a picture becomes a text box
/// below it, or on it, as in draw.io, grouped with the picture. Other shapes and lines are left out.
public enum DrawioClipboard {
    public struct Result: Equatable, Sendable {
        /// From back to front, at their places in draw.io.
        public let objects: [DrawingObject]
        /// Cells of draw.io that have no counterpart here, such as rectangles, lines and linked pictures.
        public let skipped: Int
    }

    /// Nil if the text is not from draw.io.
    public static func read(_ text: String) -> Result? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let xml = if trimmed.hasPrefix("%3CmxGraphModel") { trimmed.removingPercentEncoding } else { trimmed.hasPrefix("<mxGraphModel") ? trimmed : nil }
        guard let xml, let data = xml.data(using: .utf8) else { return nil }
        let reader = CellReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse(), reader.sawModel else { return nil }
        return convert(reader.cells)
    }

    // MARK: Cells

    struct Cell {
        var id = "", parent = "", value = "", style = ""
        var isVertex = false, isEdge = false
        var x = 0.0, y = 0.0, width = 0.0, height = 0.0
    }

    private final class CellReader: NSObject, XMLParserDelegate {
        var cells: [Cell] = []
        var sawModel = false
        private var current: Cell?

        func parser(_: XMLParser, didStartElement name: String, namespaceURI _: String?, qualifiedName _: String?, attributes: [String: String] = [:]) {
            switch name {
            case "mxGraphModel":
                sawModel = true
            case "mxCell":
                var cell = Cell()
                cell.id = attributes["id"] ?? ""
                cell.parent = attributes["parent"] ?? ""
                cell.value = attributes["value"] ?? ""
                cell.style = attributes["style"] ?? ""
                cell.isVertex = attributes["vertex"] == "1"
                cell.isEdge = attributes["edge"] == "1"
                current = cell
            case "mxGeometry" where attributes["as"] == "geometry":
                func number(_ key: String) -> Double { attributes[key].flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil } ?? 0 }
                current?.x = number("x")
                current?.y = number("y")
                current?.width = number("width")
                current?.height = number("height")
            default: break
            }
        }

        func parser(_: XMLParser, didEndElement name: String, namespaceURI _: String?, qualifiedName _: String?) {
            guard name == "mxCell", let cell = current else { return }
            cells.append(cell)
            current = nil
        }
    }

    // MARK: Converting

    private static func convert(_ cells: [Cell]) -> Result {
        let byID = Dictionary(cells.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        /// The top left corner on the page. A cell inside a group or container is placed relative to it.
        func origin(of cell: Cell, depth: Int = 0) -> (x: Double, y: Double) {
            guard depth < 64, let parent = byID[cell.parent], parent.isVertex else { return (cell.x, cell.y) }
            let base = origin(of: parent, depth: depth + 1)
            return (base.x + cell.x, base.y + cell.y)
        }
        var objects: [DrawingObject] = []
        var skipped = 0
        var count = 0
        func nextID(_ stem: String) -> String {
            count += 1
            return "\(stem)-\(count)"
        }
        for cell in cells where cell.isVertex || cell.isEdge {
            let style = Style(cell.style)
            let (x, y) = origin(of: cell)
            let width = min(max(cell.width, 1), 100_000), height = min(max(cell.height, 1), 100_000)
            let text = plainText(cell.value, isHTML: style["html"] == "1")
            if cell.isVertex, style.isImage, let image = style["image"].flatMap(ShapeImage.init(dataURI:)) {
                var picture = DrawingShape(id: nextID("image"), kind: .image, x: x, y: y, width: width, height: height)
                picture.image = image
                guard !text.isEmpty else {
                    objects.append(.shape(picture))
                    continue
                }
                var caption = textBox(nextID("text"), text, style: style, value: cell.value, frame: CGRect(x: x, y: y, width: width, height: height))
                switch style["verticalLabelPosition"] {
                case "bottom":
                    caption.y = y + height
                    caption.verticalAlignment = .top
                case "top":
                    caption.y = y - caption.height
                    caption.verticalAlignment = .bottom
                default: break
                }
                let group = nextID("group")
                picture.group = group
                caption.group = group
                objects += [.shape(picture), .shape(caption)]
            } else if cell.isVertex, style.base == "text", !text.isEmpty {
                objects.append(.shape(textBox(nextID("text"), text, style: style, value: cell.value, frame: CGRect(x: x, y: y, width: width, height: height))))
            } else if cell.isVertex || cell.isEdge, !(cell.isVertex && style.base == "group") {
                skipped += 1
            }
        }
        return Result(objects: objects, skipped: skipped)
    }

    private static func textBox(
        _ id: String, _ text: String, style: Style, value: String, frame: CGRect,
    ) -> DrawingShape {
        let size = style["fontSize"].flatMap(Double.init) ?? fontSizeInHTML(value) ?? 12
        let height = max(frame.height, (size * 1.4).rounded(.up))
        var box = DrawingShape(id: id, kind: .text, x: frame.minX, y: frame.minY, width: frame.width, height: height)
        box.label.text = text
        box.label.style.size = min(max(size, 1), 1000)
        box.label.style.alignment = HorizontalAlignment(rawValue: style["align"] ?? "center") ?? .center
        if let color = style["fontColor"].flatMap(RGBA.init(hex:)) { box.label.style.color = color }
        box.verticalAlignment = VerticalAlignment(rawValue: style["verticalAlign"] ?? "middle") ?? .middle
        return box
    }

    /// draw.io's style string: `text;html=1;align=center;`. Pictures with `;base64` in their data URI are put back together.
    struct Style {
        var base: String?
        private var values: [String: String] = [:]

        init(_ text: String) {
            var parts = text.split(separator: ";", omittingEmptySubsequences: true).map(String.init)
            var index = 0
            while index < parts.count {
                if parts[index].hasPrefix("image=data:"), !parts[index].contains(","), index + 1 < parts.count, parts[index + 1].hasPrefix("base64,") {
                    parts[index] += ";" + parts.remove(at: index + 1)
                }
                let part = parts[index]
                if let equals = part.firstIndex(of: "=") {
                    values[String(part[..<equals])] = String(part[part.index(after: equals)...])
                } else if index == 0 {
                    base = part
                }
                index += 1
            }
        }

        subscript(key: String) -> String? { values[key] }
        var isImage: Bool { values["shape"] == "image" || base == "image" }
    }

    // MARK: Labels

    /// The text of a label. With `html=1` it is HTML, whose line breaks are kept and whose tags are dropped.
    static func plainText(_ value: String, isHTML: Bool) -> String {
        var text = value
        if isHTML {
            for tag in ["<br>", "<br/>", "<br />", "</div>", "</p>", "</li>"] {
                text = text.replacingOccurrences(of: tag, with: "\n", options: .caseInsensitive)
            }
            text = text.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
            let entities = ["&nbsp;": " ", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&amp;": "&"]
            for (entity, character) in entities { text = text.replacingOccurrences(of: entity, with: character) }
        }
        let lines = LabelSource.normalized(text).split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.utf16.count <= LabelLimits.maxLabelLength ? joined : String(decoding: joined.utf16.prefix(LabelLimits.maxLabelLength), as: UTF16.self)
    }

    /// The first `font-size: 36px` in a label's HTML.
    private static func fontSizeInHTML(_ value: String) -> Double? {
        guard let range = value.range(of: #"font-size:\s*([0-9.]+)px"#, options: .regularExpression) else { return nil }
        return Double(value[range].drop { !$0.isNumber }.prefix { $0.isNumber || $0 == "." })
    }
}
