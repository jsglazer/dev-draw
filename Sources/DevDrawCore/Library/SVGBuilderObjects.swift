import CoreGraphics
import Foundation

/// Turns what an SVG file draws into objects.
extension SVGBuilder {
    mutating func add(_ shape: DrawingShape, _ name: String?) {
        var shape = shape
        shape.name = name
        items.append(.object(.shape(shape)))
    }

    var newID: String { "part-\(items.count + 1)" }

    /// The frame that a rectangle has after a transformation, or nil if it is slanted then.
    static func frame(_ box: CGRect, _ transform: CGAffineTransform) -> RotatedRect? {
        let across = hypot(transform.a, transform.b), down = hypot(transform.c, transform.d)
        guard across > 0, down > 0, abs(transform.a * transform.c + transform.b * transform.d) < 1e-3 * across * down else { return nil }
        let middle = CGPoint(x: box.midX, y: box.midY).applying(transform), width = box.width * across, height = box.height * down
        let degrees = DrawingShape.normalized(atan2(transform.b, transform.a) * 180 / .pi)
        return RotatedRect(x: middle.x - width / 2, y: middle.y - height / 2, width: width, height: height, degrees: abs(degrees) < 0.005 ? 0 : degrees)
    }

    /// Adds a rectangle or ellipse. False if it is slanted, so that only a path can show it.
    mutating func addFramed(_ kind: ShapeKind, _ box: CGRect, radius: Double = 0, _ state: State, _ name: String?) -> Bool {
        guard let frame = Self.frame(box, state.transform) else { return false }
        let fill = paint("fill", state), stroke = stroke(state)
        guard fill != nil || stroke.color != nil else { return true }
        var shape = DrawingShape(
            id: newID, kind: kind, x: frame.x, y: frame.y, width: max(0.01, frame.width), height: max(0.01, frame.height),
        )
        (shape.rotation, shape.fill, shape.stroke, shape.radius) = (frame.degrees, fill, stroke, min(DrawingLimits.distance.upperBound, radius * state.scale))
        add(shape, name)
        return true
    }

    /// Adds a line with free ends, and bends in between.
    mutating func addLine(_ points: [CGPoint], _ state: State, _ name: String?) {
        let stroke = stroke(state), points = points.map { DrawingPoint($0.applying(state.transform)) }
        guard stroke.color != nil, let first = points.first, let last = points.last, points.count <= DrawingLimits.maxPoints else { return }
        var line = Connector(id: newID, from: ConnectorEnd(.free(first)), to: ConnectorEnd(.free(last)))
        (line.points, line.stroke, line.name) = (Array(points.dropFirst().dropLast()), stroke, name)
        (line.startArrow, line.endArrow) = (hasMarker("marker-start", state) ? .arrow : .none, hasMarker("marker-end", state) ? .arrow : .none)
        items.append(.object(.connector(line)))
    }

    func hasMarker(_ key: String, _ state: State) -> Bool { reference(state.looks[key]) != nil }

    // swiftlint:disable:next cyclomatic_complexity
    mutating func addPath(_ path: CGPath, _ state: State, _ name: String?) {
        var transform = state.transform
        guard let placed = path.copy(using: &transform) else { return }
        let box = placed.boundingBoxOfPath
        guard !box.isNull, box.width.isFinite, box.height.isFinite else { return }
        let lines = Self.simplified(placed.polylines(steps: 24), size: max(box.width, box.height))
        let fill = paint("fill", state), stroke = stroke(state)
        guard !lines.isEmpty, fill != nil || stroke.color != nil else { return }
        if hasMarker("marker-start", state) || hasMarker("marker-end", state) {
            if fill == nil, lines.count == 1, !lines[0].isClosed, !path.isCurved {
                return addLine(path.polylines().flatMap(\.points).map(\.cgPoint), state, name)
            }
            note("arrowheads on curves and shapes were left out")
        }
        let rule: CGPathFillRule = state.looks["fill-rule"] == "evenodd" ? .evenOdd : .winding
        guard let fill, lines.count > 1 || rule == .evenOdd else {
            for line in lines { add(Self.shape(newID, line.points, isClosed: line.isClosed, fill, stroke), name) }
            return
        }
        // Parts inside each other can be holes. A path of DevDraw has a single outline, so a hole is joined to it by a cut without width.
        let areas = CGPath.outlines(lines.map(\.points)).componentsSeparated(using: rule).map { $0.polylines().map(\.points).filter { $0.count > 2 } }
        if areas.count == lines.count, areas.allSatisfy({ $0.count == 1 }), lines.allSatisfy(\.isClosed) {
            for line in lines { add(Self.shape(newID, line.points, isClosed: true, fill, stroke), name) }
            return
        }
        for rings in areas {
            guard let outline = Self.joined(rings) else { continue }
            add(Self.shape(newID, outline, isClosed: true, fill, Stroke(color: nil, width: DrawingDefaults.strokeWidth)), name)
        }
        // The cuts must not be drawn, so the lines are paths of their own.
        if stroke.color != nil { for line in lines { add(Self.shape(newID, line.points, isClosed: line.isClosed, nil, stroke), name) } }
    }

    static func shape(_ id: String, _ points: [DrawingPoint], isClosed: Bool, _ fill: RGBA?, _ stroke: Stroke) -> DrawingShape {
        var shape = FreeformLine.shape(id: id, through: FreeformLine.limited(points), isClosed: isClosed)
        (shape.isSmooth, shape.fill, shape.stroke) = (false, fill, stroke)
        return shape
    }

    typealias Line = (points: [DrawingPoint], isClosed: Bool)

    /// Leaves out points that nobody would miss, and more of them if there are too many for one path.
    static func simplified(_ lines: [Line], size: Double) -> [Line] {
        var tolerance = max(1e-6, min(0.05, size / 2000)), lines = lines
        while true {
            lines = lines.compactMap { line in
                guard line.isClosed else { return (simplified(line.points, tolerance), false) }
                let points = Array(simplified(line.points + line.points.prefix(1), tolerance).dropLast())
                return points.count > 1 ? (points, true) : nil
            }
            // Each hole needs two more points.
            if lines.reduce(0, { $0 + $1.points.count + 2 }) <= DrawingLimits.maxPoints || tolerance > size { return lines }
            tolerance *= 4
        }
    }

    /// Works on one stretch after another, because the time it takes can grow with the square of the length.
    static func simplified(_ points: [DrawingPoint], _ tolerance: Double) -> [DrawingPoint] {
        let stretch = 100
        guard points.count > stretch else { return FreeformLine.simplified(points, tolerance: tolerance) }
        return stride(from: 0, to: points.count - 1, by: stretch).flatMap { start in
            FreeformLine.simplified(Array(points[start ... min(start + stretch, points.count - 1)]), tolerance: tolerance).dropLast()
        } + points.suffix(1)
    }

    /// One outline of an area and its holes.
    static func joined(_ rings: [[DrawingPoint]]) -> [DrawingPoint]? {
        let sorted = rings.map { ($0, ShapeMeasure.signedArea(of: $0)) }.sorted { abs($0.1) > abs($1.1) }
        guard let (first, area) = sorted.first, area != 0 else { return nil }
        var outline = first
        for (ring, holeArea) in sorted.dropFirst() where holeArea != 0 {
            // A hole has to run the other way round, or it would be filled as well.
            let hole = (holeArea > 0) == (area > 0) ? ring.reversed() : ring
            var best = (outline: 0, hole: 0, distance: Double.infinity)
            for (i, a) in outline.enumerated() {
                for (j, b) in hole.enumerated() {
                    let distance = (a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)
                    if distance < best.distance { best = (i, j, distance) }
                }
            }
            var next = Array(outline[...best.outline])
            next += hole[best.hole...]
            next += hole[...best.hole]
            next += outline[best.outline...]
            outline = next
        }
        return outline.count <= DrawingLimits.maxPoints ? outline : nil
    }

    mutating func addImage(_ node: SVGNode, _ state: State, _ name: String?) {
        let box = CGRect(x: value(node, "x"), y: value(node, "y"), width: value(node, "width"), height: value(node, "height"))
        guard let image = (node.attributes["href"] ?? node.attributes["xlink:href"]).flatMap(ShapeImage.init(dataURI:)), box.width > 0, box.height > 0,
              let frame = Self.frame(box, state.transform) else { return note("some pictures in the file were left out") }
        var shape = DrawingShape(id: newID, kind: .image, x: frame.x, y: frame.y, width: max(0.01, frame.width), height: max(0.01, frame.height))
        (shape.rotation, shape.image) = (frame.degrees, image)
        add(shape, name)
    }
}

/// Texts.
extension SVGBuilder {
    mutating func addText(_ node: SVGNode, _ state: State, _ name: String?) {
        var runs = [Text(state: state, x: 0, y: 0, name: name)]
        collect(node, state, &runs)
        items += runs.map(Item.text)
    }

    func collect(_ node: SVGNode, _ state: State, _ runs: inout [Text]) {
        func number(_ key: String) -> Double? {
            guard let word = node.attributes[key]?.split(whereSeparator: { $0 == "," || $0.isWhitespace }).first.map(String.init) else { return nil }
            return word.hasSuffix("em") ? Double(word.dropLast(2)).map { $0 * state.fontSize } : Double(word) ?? SVGPicture.length(word)
        }
        // Only an absolute place starts a new text. The rest are shifts within a line.
        let x = number("x"), y = number("y"), last = runs[runs.count - 1]
        if x != nil || y != nil {
            runs.append(Text(state: state, x: (x ?? last.x) + (number("dx") ?? 0), y: (y ?? last.y) + (number("dy") ?? 0), name: last.name))
        } else if last.text.allSatisfy(\.isWhitespace) {
            runs[runs.count - 1] = Text(state: state, x: last.x + (number("dx") ?? 0), y: last.y + (number("dy") ?? 0), name: last.name)
        }
        for part in node.content {
            switch part {
            case let .text(text): runs[runs.count - 1].text += text.value
            case let .node(child):
                if ["tspan", "a", "textPath"].contains(child.localName), styles.looks(of: child)["display"] != "none" {
                    collect(child, self.state(of: child, state), &runs)
                }
            }
        }
    }

    /// Everything that was found. Texts get their size here.
    mutating func objects(_ measure: (ObjectLabel) -> SVGDrawing.TextSize?) -> [DrawingObject] {
        let items = items
        return items.enumerated().compactMap { index, item in
            switch item {
            case let .object(object): object
            case let .text(text): shape(for: text, id: "part-\(index + 1)", measure).map(DrawingObject.shape)
            }
        }
    }

    mutating func shape(for text: Text, id: String, _ measure: (ObjectLabel) -> SVGDrawing.TextSize?) -> DrawingShape? {
        let words = text.text.split(whereSeparator: \.isWhitespace).joined(separator: " "), state = text.state
        guard !words.isEmpty, let color = paint("fill", state) ?? paint("stroke", state) else { return nil }
        var source = ImageField.escaped(words)
        if ["italic", "oblique"].contains(state.looks["font-style"]) { source = "*\(source)*" }
        if ["bold", "bolder"].contains(state.looks["font-weight"]) || (Int(state.looks["font-weight"] ?? "") ?? 0) >= 600 { source = "**\(source)**" }
        guard source.utf16.count <= LabelLimits.maxLabelLength else { return nil }
        let size = min(DrawingLimits.fontSize.upperBound, max(DrawingLimits.fontSize.lowerBound, state.fontSize * state.scale))
        let anchor = state.looks["text-anchor"]
        let alignment: HorizontalAlignment = anchor == "middle" ? .center : anchor == "end" ? .right : .left
        let label = ObjectLabel(text: source, style: LabelStyle(font: Self.font(state.looks["font-family"]), size: size, alignment: alignment, color: color))
        let room = measure(label) ?? SVGDrawing.TextSize(width: 0.62 * size * Double(words.count), height: 1.3 * size, baseline: size)
        // A little wider, so that rounding never breaks the line.
        let width = room.width.rounded(.up) + 4, height = room.height.rounded(.up)
        let raise = switch state.looks["dominant-baseline"] {
        case "middle", "central": 0.35 * size
        case "hanging", "text-before-edge": 0.8 * size
        default: 0.0
        }
        let side = switch alignment {
        case .left: width / 2
        case .center: 0.0
        case .right: -width / 2
        }
        let start = DrawingPoint(CGPoint(x: text.x, y: text.y).applying(state.transform)), angle = DrawingShape.normalized(state.angle)
        let middle = (start + DrawingPoint(x: side, y: raise - room.baseline + height / 2)).turned(by: angle, about: start)
        var shape = DrawingShape(id: id, kind: .text, x: middle.x - width / 2, y: middle.y - height / 2, width: width, height: height)
        (shape.label, shape.rotation, shape.name) = (label, abs(angle) < 0.005 ? 0 : angle, text.name)
        return shape
    }

    static func font(_ names: String?) -> LabelFont {
        guard let first = names?.split(separator: ",").first?.trimmingCharacters(in: CharacterSet(charactersIn: "'\" ")) else { return .inter }
        return switch first.lowercased() {
        case "sans-serif", "system-ui", "ui-sans-serif", "-apple-system", "inherit": .inter
        case "serif", "ui-serif": .stixTwoText
        case "monospace", "ui-monospace": .jetBrainsMono
        default: LabelFont(rawValue: first) ?? .inter
        }
    }
}

private extension CGPath {
    static func outlines(_ outlines: [[DrawingPoint]]) -> CGPath {
        let path = CGMutablePath()
        for points in outlines where points.count > 2 {
            path.addLines(between: points.map(\.cgPoint))
            path.closeSubpath()
        }
        return path
    }

    var isCurved: Bool {
        var isCurved = false
        applyWithBlock { if [.addCurveToPoint, .addQuadCurveToPoint].contains($0.pointee.type) { isCurved = true } }
        return isCurved
    }
}
