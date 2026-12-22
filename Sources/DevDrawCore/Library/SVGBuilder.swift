import CoreGraphics
import Foundation

/// Goes through an SVG file and collects what it draws.
struct SVGBuilder {
    struct State {
        var transform: CGAffineTransform
        /// The properties that elements take over from those around them.
        var looks: [String: String] = [:]
        var fontSize = 16.0
        /// Of everything around, multiplied. Where parts overlap this is only nearly right.
        var opacity = 1.0

        init(transform: CGAffineTransform) { self.transform = transform }

        var scale: Double { abs(transform.a * transform.d - transform.b * transform.c).squareRoot() }
        var angle: Double { atan2(transform.b, transform.a) * 180 / .pi }
    }

    enum Item { case object(DrawingObject), text(Text) }

    /// Text that starts at one place.
    struct Text {
        var state: State
        var x, y: Double
        var text = ""
        var name: String?
    }

    static let inherited: Set<String> = [
        "fill", "stroke", "stroke-width", "stroke-dasharray", "fill-opacity", "stroke-opacity", "fill-rule", "font-family", "font-weight", "font-style",
        "text-anchor", "color", "visibility", "dominant-baseline", "marker-start", "marker-end",
    ]
    /// Files can use a part again and again, which can make a small file endless.
    static let maxVisits = 50000

    let styles: SVGStyleSheet
    var byID: [String: SVGNode] = [:]
    var items: [Item] = []
    private(set) var notes: [String] = []
    var visits = 0
    var uses = 0

    init(_ root: SVGNode) {
        styles = SVGStyleSheet(root)
        var open = [root]
        while let node = open.popLast() {
            if let id = node.attributes["id"], byID[id] == nil { byID[id] = node }
            for case let .node(child) in node.content { open.append(child) }
        }
    }

    var isTooLarge: Bool { visits > Self.maxVisits || items.count > SVGDrawing.maxObjects }

    mutating func note(_ text: String) { if !notes.contains(text) { notes.append(text) } }

    // MARK: Elements

    func state(of node: SVGNode, _ parent: State) -> State {
        var state = parent
        let looks = styles.looks(of: node)
        for (key, value) in looks where Self.inherited.contains(key) && value != "inherit" { state.looks[key] = value }
        if let transform = looks["transform"] {
            state.transform = SVGFieldFinder.matrix(transform.replacing("px", with: "").replacing("deg", with: "")).concatenating(parent.transform)
        }
        if let size = looks["font-size"] {
            if size.hasSuffix("%") { state.fontSize = (Double(size.dropLast()) ?? 100) / 100 * parent.fontSize } else if size.hasSuffix("em") {
                state.fontSize = (Double(size.dropLast(size.hasSuffix("rem") ? 3 : 2)) ?? 1) * (size.hasSuffix("rem") ? 16 : parent.fontSize)
            } else { state.fontSize = SVGPicture.length(size) ?? parent.fontSize }
        }
        state.opacity *= Self.fraction(looks["opacity"])
        return state
    }

    static func fraction(_ text: String?) -> Double {
        guard let text else { return 1 }
        let value = text.hasSuffix("%") ? Double(text.dropLast()).map { $0 / 100 } : Double(text)
        return min(1, max(0, value ?? 1))
    }

    mutating func addContent(of node: SVGNode, _ state: State) {
        for case let .node(child) in node.content {
            guard !isTooLarge else { return }
            add(child, state)
            // Of these, only the first one that can be shown counts.
            if node.localName == "switch", child.localName != "foreignObject" { return }
        }
    }

    mutating func add(_ node: SVGNode, _ parent: State) {
        visits += 1
        guard !isTooLarge else { return }
        let looks = styles.looks(of: node)
        guard looks["display"] != "none" else { return }
        let state = state(of: node, parent)
        for key in ["filter", "mask", "clip-path"] where looks[key].map({ $0 != "none" }) == true { note("filters, masks and clipping were left out") }
        switch node.localName {
        case "g", "a", "switch": addContent(of: node, state)
        case "svg": addContent(of: node, viewport(node, state, width: node.attributes["width"], height: node.attributes["height"]))
        case "use": addUse(node, state)
        case "foreignObject": note("HTML text was left out")
        default:
            guard state.looks["visibility"] ?? "visible" == "visible", state.opacity > 0 else { return }
            addShape(node, state)
        }
    }

    /// The inside of an element with a view of its own: it starts at its `x` and `y`, and its `viewBox` fills it.
    func viewport(_ node: SVGNode, _ state: State, width: String?, height: String?) -> State {
        var state = state
        state.transform = state.transform.translatedBy(x: value(node, "x"), y: value(node, "y"))
        let box = SVGFieldFinder.numbers(node.attributes["viewBox"] ?? "")
        guard box.count == 4, box[2] > 0, box[3] > 0 else { return state }
        let width = SVGPicture.length(width) ?? box[2], height = SVGPicture.length(height) ?? box[3]
        let scale = min(width / box[2], height / box[3])
        state.transform = state.transform.translatedBy(x: (width - scale * box[2]) / 2, y: (height - scale * box[3]) / 2)
            .scaledBy(x: scale, y: scale).translatedBy(x: -box[0], y: -box[1])
        return state
    }

    mutating func addUse(_ node: SVGNode, _ state: State) {
        guard let target = reference(node.attributes["href"] ?? node.attributes["xlink:href"]), uses < 20 else { return }
        uses += 1
        defer { uses -= 1 }
        var state = state
        state.transform = state.transform.translatedBy(x: value(node, "x"), y: value(node, "y"))
        guard target.localName == "symbol" else { return add(target, state) }
        let size = (node.attributes["width"] ?? target.attributes["width"], node.attributes["height"] ?? target.attributes["height"])
        addContent(of: target, viewport(target, self.state(of: target, state), width: size.0, height: size.1))
    }

    /// The element that `#name` or `url(#name)` means.
    func reference(_ text: String?) -> SVGNode? {
        guard let text, let mark = text.firstIndex(of: "#") else { return nil }
        return byID[text[text.index(after: mark)...].trimmingCharacters(in: CharacterSet(charactersIn: ")'\" "))]
    }

    /// A length, which may be negative. A percentage counts as nothing.
    func value(_ node: SVGNode, _ key: String) -> Double {
        guard let text = styles.looks(of: node)[key]?.trimmingCharacters(in: .whitespaces) else { return 0 }
        if let number = Double(text) { return number.isFinite ? number : 0 }
        if text.hasPrefix("-") { return -(SVGPicture.length(String(text.dropFirst())) ?? 0) }
        return SVGPicture.length(text) ?? 0
    }

    static func name(of node: SVGNode) -> String? {
        var name = node.attributes["inkscape:label"]
        for case let .node(child) in node.content where name == nil && child.localName == "title" {
            name = child.content.compactMap { if case let .text(text) = $0 { text.value } else { nil } }.joined()
        }
        guard let clean = name.map({ $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }), !clean.isEmpty else { return nil }
        return String(clean.prefix(DrawingLimits.maxName / 2))
    }

    // swiftlint:disable:next cyclomatic_complexity
    mutating func addShape(_ node: SVGNode, _ state: State) {
        let name = Self.name(of: node)
        func value(_ key: String) -> Double { self.value(node, key) }
        switch node.localName {
        case "rect":
            let box = CGRect(x: value("x"), y: value("y"), width: value("width"), height: value("height"))
            let looks = styles.looks(of: node), radii = (looks["rx"] == nil ? value("ry") : value("rx"), looks["ry"] == nil ? value("rx") : value("ry"))
            let rx = min(max(0, radii.0), box.width / 2), ry = min(max(0, radii.1), box.height / 2)
            guard box.width > 0, box.height > 0 else { return }
            if abs(rx - ry) < 0.01 * max(rx, ry, 1), addFramed(.rectangle, box, radius: rx, state, name) { return }
            addPath(CGPath(roundedRect: box, cornerWidth: rx, cornerHeight: ry, transform: nil), state, name)
        case "circle", "ellipse":
            let isCircle = node.localName == "circle", rx = value(isCircle ? "r" : "rx"), ry = value(isCircle ? "r" : "ry")
            guard rx > 0, ry > 0 else { return }
            let box = CGRect(x: value("cx") - rx, y: value("cy") - ry, width: 2 * rx, height: 2 * ry)
            if !addFramed(.ellipse, box, state, name) { addPath(CGPath(ellipseIn: box, transform: nil), state, name) }
        case "line":
            addLine([CGPoint(x: value("x1"), y: value("y1")), CGPoint(x: value("x2"), y: value("y2"))], state, name)
        case "polyline", "polygon":
            let numbers = SVGFieldFinder.numbers(node.attributes["points"] ?? "")
            let points = stride(from: 0, to: numbers.count - 1, by: 2).map { CGPoint(x: numbers[$0], y: numbers[$0 + 1]) }
            guard points.count > 1 else { return }
            let path = CGMutablePath()
            path.addLines(between: points)
            if node.localName == "polygon" { path.closeSubpath() }
            addPath(path, state, name)
        case "path": addPath(SVGPathData.path(styles.looks(of: node)["d"] ?? ""), state, name)
        case "image": addImage(node, state, name)
        case "text": addText(node, state, name)
        default: break
        }
    }
}

/// Colours and lines.
extension SVGBuilder {
    mutating func paint(_ key: String, _ state: State) -> RGBA? {
        let text = state.looks[key] ?? (key == "fill" ? "black" : "none")
        guard text != "none" else { return nil }
        var color: RGBA?
        if text.hasPrefix("url(") {
            if let node = reference(text.split(separator: ")").first.map(String.init)) {
                note(node.localName.hasSuffix("Gradient") ? "gradients became plain colours" : "patterns became plain colours")
                color = average(of: node)
            }
            // After the reference, a colour may stand for the case that it cannot be used.
            color = color ?? text.split(separator: ")", maxSplits: 1).dropFirst().first.flatMap { SVGColor.color(String($0)) } ?? RGBA(hex: "#BFBFBF")
        } else { color = SVGColor.color(text == "currentColor" || text == "currentcolor" ? state.looks["color"] ?? "black" : text) }
        guard var color else { return key == "fill" ? .black : nil }
        color.alpha *= Self.fraction(state.looks[key + "-opacity"]) * state.opacity
        return color.alpha > 0 ? color : nil
    }

    func average(of gradient: SVGNode) -> RGBA? {
        var node = gradient
        for _ in 0 ..< 5 {
            let colors = node.content.compactMap { part -> RGBA? in
                guard case let .node(stop) = part, stop.localName == "stop" else { return nil }
                let looks = styles.looks(of: stop)
                var color = SVGColor.color(looks["stop-color"] ?? "black") ?? .black
                color.alpha *= Self.fraction(looks["stop-opacity"])
                return color
            }
            if !colors.isEmpty {
                func mean(_ part: KeyPath<RGBA, Double>) -> Double { colors.reduce(0) { $0 + $1[keyPath: part] } / Double(colors.count) }
                return RGBA(red: mean(\.red), green: mean(\.green), blue: mean(\.blue), alpha: mean(\.alpha))
            }
            // The colours can be in another gradient.
            guard let next = reference(node.attributes["href"] ?? node.attributes["xlink:href"]) else { return nil }
            node = next
        }
        return nil
    }

    mutating func stroke(_ state: State) -> Stroke {
        let own = state.looks["stroke-width"].map { Double($0) ?? SVGPicture.length($0) ?? 0 } ?? 1
        let width = min(DrawingLimits.strokeWidth.upperBound, max(0, own * state.scale))
        guard width > 0, let color = paint("stroke", state) else { return Stroke(color: nil, width: DrawingDefaults.strokeWidth) }
        let dashes = SVGFieldFinder.numbers((state.looks["stroke-dasharray"] ?? "").replacing("px", with: "")).filter { $0 >= 0 }
        let isSolid = dashes.allSatisfy { $0 == 0 }
        return Stroke(color: color, width: width, dash: isSolid ? .solid : dashes[0] <= 1.2 * own ? .dotted : .dashed)
    }
}
