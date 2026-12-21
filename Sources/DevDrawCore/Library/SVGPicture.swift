import CoreGraphics
import Foundation

/// An SVG file for the image library. Text with placeholders such as `{{ip}}` is taken out of the picture and becomes fields at the same spots.
public struct SVGPicture: Equatable, Sendable {
    /// The file without the texts that became fields, and with a plain size in points.
    public let data: Data
    public let width, height: Double
    public let fields: [ImageField]

    /// Nil if the data is not an SVG file, or has no size.
    public init?(_ bytes: Data) {
        let tree = SVGTree()
        let parser = XMLParser(data: bytes)
        parser.shouldResolveExternalEntities = false
        parser.delegate = tree
        guard parser.parse(), let root = tree.root, root.localName == "svg", let box = Self.box(of: root) else { return nil }
        // The height follows the drawing's own proportions, so a field's place is the same fraction of both.
        width = (Self.length(root.attributes["width"]) ?? box.width).rounded(.up)
        height = max(1, (width * box.height / box.width).rounded())
        var finder = SVGFieldFinder(box: box)
        finder.look(at: root, SVGFieldFinder.State())
        fields = Array(finder.fields.prefix(DrawingLimits.maxFields))
        root.attributes["width"] = "\(width)"
        root.attributes["height"] = "\(height)"
        root.attributes["viewBox"] = [box.minX, box.minY, box.width, box.height].map { "\($0)" }.joined(separator: " ")
        if root.attributes["xmlns"] == nil, root.name == "svg" { root.attributes["xmlns"] = "http://www.w3.org/2000/svg" }
        data = Data(root.xml.utf8)
    }

    private static func box(of root: SVGNode) -> CGRect? {
        let numbers = SVGFieldFinder.numbers(root.attributes["viewBox"] ?? "")
        if numbers.count == 4, numbers[2] > 0, numbers[3] > 0 { return CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3]) }
        guard let width = length(root.attributes["width"]), let height = length(root.attributes["height"]) else { return nil }
        return CGRect(x: 0, y: 0, width: width, height: height)
    }

    /// A length in pixels of an SVG, which count as points. Nil for none or a percentage.
    static func length(_ text: String?) -> Double? {
        guard let text = text?.trimmingCharacters(in: .whitespaces) else { return nil }
        let digits = text.prefix { "+-.0123456789".contains($0) }
        let units = ["": 1, "px": 1, "pt": 4.0 / 3, "pc": 16, "in": 96, "cm": 96 / 2.54, "mm": 96 / 25.4]
        guard let value = Double(digits), let unit = units[text.dropFirst(digits.count).lowercased()],
              (0.01 ... 100_000).contains(value * unit) else { return nil }
        return value * unit
    }
}

/// An element of an SVG file.
private final class SVGNode {
    enum Content { case node(SVGNode), text(SVGText) }

    let name: String
    var attributes: [String: String]
    var content: [Content] = []

    init(_ name: String, _ attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }

    /// The name without the prefix of a namespace.
    var localName: Substring { name.split(separator: ":").last ?? "" }

    var xml: String {
        let attributes = attributes.sorted { $0.key < $1.key }.map { " \($0.key)=\"\(Self.escaped($0.value))\"" }.joined()
        let inside = content.map { part in
            switch part {
            case let .node(node): node.xml
            case let .text(text): Self.escaped(text.value)
            }
        }.joined()
        return "<\(name)\(attributes)>\(inside)</\(name)>"
    }

    private static func escaped(_ text: String) -> String {
        text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;").replacing("\"", with: "&quot;")
    }
}

private final class SVGText {
    var value: String
    init(_ value: String) { self.value = value }
}

private final class SVGTree: NSObject, XMLParserDelegate {
    private(set) var root: SVGNode?
    private var open: [SVGNode] = []
    /// No real picture is nested this deep, and going through it could exhaust the stack.
    private static let maxDepth = 500

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI _: String?, qualifiedName _: String?, attributes: [String: String]) {
        guard open.count < Self.maxDepth else { return parser.abortParsing() }
        let node = SVGNode(name, attributes)
        if let parent = open.last { parent.content.append(.node(node)) } else if root == nil { root = node }
        open.append(node)
    }

    func parser(_: XMLParser, didEndElement _: String, namespaceURI _: String?, qualifiedName _: String?) { _ = open.popLast() }
    func parser(_: XMLParser, foundCharacters text: String) { open.last?.content.append(.text(SVGText(text))) }
    func parser(_: XMLParser, foundCDATA data: Data) { open.last?.content.append(.text(SVGText(String(decoding: data, as: UTF8.self)))) }
}

/// Finds the texts with placeholders, and where they are on the picture. It knows attributes and `style`, not style sheets.
private struct SVGFieldFinder {
    struct State {
        var transform = CGAffineTransform.identity
        var size = 16.0
        var anchor = "start"
        var fill = "black"
        var weight = "normal"
        var baseline = "auto"
        var x = 0.0, y = 0.0
    }

    /// Text that is drawn from one place on.
    private final class Run {
        let state: State
        var texts: [SVGText] = []
        init(_ state: State) { self.state = state }
    }

    let box: CGRect
    var fields: [ImageField] = []
    private var runs: [Run] = []

    init(box: CGRect) { self.box = box }

    static func numbers(_ text: String) -> [Double] { text.split { $0 == "," || $0.isWhitespace }.compactMap { Double($0) } }

    mutating func look(at node: SVGNode, _ state: State) {
        // What is in these is not drawn where it stands.
        guard !["defs", "symbol", "clipPath", "mask", "pattern", "marker", "style", "script", "metadata"].contains(node.localName) else { return }
        let state = Self.state(of: node, state)
        if node.localName == "text" {
            var state = state
            (state.x, state.y) = (0, 0)
            runs = []
            collect(node, state)
            runs.forEach { take($0) }
            return
        }
        for case let .node(child) in node.content { look(at: child, state) }
    }

    private mutating func collect(_ node: SVGNode, _ parent: State) {
        func first(_ key: String) -> Double? {
            guard let word = node.attributes[key]?.split(whereSeparator: { $0 == "," || $0.isWhitespace }).first.map(String.init) else { return nil }
            return word.hasSuffix("em") ? Double(word.dropLast(2)).map { $0 * parent.size } : SVGPicture.length(word) ?? Double(word)
        }
        var state = parent
        // A line below another one starts from where that one stood.
        if let last = runs.last { (state.x, state.y) = (last.state.x, last.state.y) }
        let moves = ["x", "y", "dx", "dy"].contains { node.attributes[$0] != nil }
        state.x = (first("x") ?? state.x) + (first("dx") ?? 0)
        state.y = (first("y") ?? state.y) + (first("dy") ?? 0)
        if moves || runs.isEmpty { runs.append(Run(state)) }
        for part in node.content {
            switch part {
            case let .text(text): runs.last?.texts.append(text)
            case let .node(child): if child.localName == "tspan" { collect(child, Self.state(of: child, state)) }
            }
        }
    }

    private mutating func take(_ run: Run) {
        let text = run.texts.map(\.value).joined().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !ImageField.names(in: text).isEmpty else { return }
        for part in run.texts { part.value = "" }
        let state = run.state
        let shift = ["middle", "central"].contains(state.baseline) ? 0.35 * state.size : 0
        let point = CGPoint(x: state.x, y: state.y + shift).applying(state.transform)
        let matrix = state.transform, scale = abs(matrix.a * matrix.d - matrix.b * matrix.c).squareRoot()
        fields.append(ImageField(
            text: text, place: DrawingPoint(x: (point.x - box.minX) / box.width, y: (point.y - box.minY) / box.height), size: state.size * scale / box.height,
            alignment: state.anchor == "middle" ? .center : state.anchor == "end" ? .right : .left, color: Self.color(state.fill),
            isBold: state.weight == "bold" || (Int(state.weight) ?? 0) >= 600,
        ))
    }

    // MARK: Attributes

    private static func state(of node: SVGNode, _ parent: State) -> State {
        var looks = node.attributes
        for rule in (node.attributes["style"] ?? "").split(separator: ";") {
            let parts = rule.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2 { looks[parts[0]] = parts[1] }
        }
        var state = parent
        if let transform = node.attributes["transform"] { state.transform = matrix(transform).concatenating(parent.transform) }
        if let size = looks["font-size"] {
            if size.hasSuffix("em") { state.size = (Double(size.dropLast(2)) ?? 1) * parent.size } else { state.size = SVGPicture.length(size) ?? parent.size }
        }
        state.anchor = looks["text-anchor"] ?? parent.anchor
        state.fill = looks["fill"] ?? parent.fill
        state.weight = looks["font-weight"] ?? parent.weight
        state.baseline = looks["dominant-baseline"] ?? parent.baseline
        return state
    }

    private static func matrix(_ text: String) -> CGAffineTransform {
        var result = CGAffineTransform.identity
        for step in text.split(separator: ")") {
            let parts = step.split(separator: "(", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let n = numbers(String(parts[1]))
            let next: CGAffineTransform? = switch (parts[0].trimmingCharacters(in: CharacterSet(charactersIn: " ,\n\t")), n.count) {
            case ("translate", 1...): CGAffineTransform(translationX: n[0], y: n.count > 1 ? n[1] : 0)
            case ("scale", 1...): CGAffineTransform(scaleX: n[0], y: n.count > 1 ? n[1] : n[0])
            case ("rotate", 3...): CGAffineTransform(translationX: n[1], y: n[2]).rotated(by: n[0] * .pi / 180).translatedBy(x: -n[1], y: -n[2])
            case ("rotate", 1...): CGAffineTransform(rotationAngle: n[0] * .pi / 180)
            case ("matrix", 6): CGAffineTransform(a: n[0], b: n[1], c: n[2], d: n[3], tx: n[4], ty: n[5])
            default: nil
            }
            // The last one counts first.
            if let next { result = next.concatenating(result) }
        }
        return result
    }

    private static func color(_ text: String) -> RGBA {
        let text = text.trimmingCharacters(in: .whitespaces).lowercased()
        if text.hasPrefix("#") {
            let digits = text.dropFirst()
            return RGBA(hex: digits.count == 3 ? "#" + digits.map { "\($0)\($0)" }.joined() : text) ?? .black
        }
        if text.hasPrefix("rgb(") {
            let parts = numbers(String(text.dropFirst(4)).replacing(")", with: ""))
            if parts.count == 3 { return RGBA(red: min(1, parts[0] / 255), green: min(1, parts[1] / 255), blue: min(1, parts[2] / 255)) }
        }
        let names = [
            "white": "#FFFFFF", "red": "#FF0000", "green": "#008000", "blue": "#0000FF", "yellow": "#FFFF00", "orange": "#FFA500", "purple": "#800080",
            "gray": "#808080", "grey": "#808080", "silver": "#C0C0C0", "navy": "#000080", "teal": "#008080", "maroon": "#800000", "lime": "#00FF00",
            "darkgray": "#A9A9A9", "darkgrey": "#A9A9A9", "lightgray": "#D3D3D3", "lightgrey": "#D3D3D3",
        ]
        return names[text].flatMap(RGBA.init(hex:)) ?? .black
    }
}
