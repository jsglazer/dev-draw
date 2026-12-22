import Foundation

/// Colours as SVG files write them.
enum SVGColor {
    /// Nil for `none`, for a reference such as `url(#a)`, and for anything unknown.
    static func color(_ text: String) -> RGBA? {
        let text = text.trimmingCharacters(in: .whitespaces).lowercased()
        if text.hasPrefix("#") {
            let digits = text.dropFirst()
            return RGBA(hex: digits.count == 3 || digits.count == 4 ? "#" + digits.map { "\($0)\($0)" }.joined() : text)
        }
        if let open = text.firstIndex(of: "("), text.hasSuffix(")") { return function(text[..<open], text[text.index(after: open)...].dropLast()) }
        return names[text].flatMap { RGBA(hex: "#" + $0) }
    }

    /// `rgb()`, `rgba()`, `hsl()` and `hsla()`, with commas or spaces.
    private static func function(_ name: Substring, _ inside: Substring) -> RGBA? {
        let parts = inside.split { $0 == "," || $0 == "/" || $0.isWhitespace }
        func value(_ index: Int, whole: Double) -> Double? {
            guard parts.indices.contains(index) else { return nil }
            let part = parts[index]
            return part.hasSuffix("%") ? Double(part.dropLast()).map { $0 / 100 } : Double(part.replacing("deg", with: "")).map { $0 / whole }
        }
        let alpha = min(1, max(0, value(3, whole: 1) ?? 1))
        switch name {
        case "rgb", "rgba":
            guard let red = value(0, whole: 255), let green = value(1, whole: 255), let blue = value(2, whole: 255) else { return nil }
            return RGBA(red: min(1, max(0, red)), green: min(1, max(0, green)), blue: min(1, max(0, blue)), alpha: alpha)
        case "hsl", "hsla":
            guard let hue = value(0, whole: 360), let saturation = value(1, whole: 100), let light = value(2, whole: 100) else { return nil }
            func channel(_ offset: Double) -> Double {
                let place = (offset + hue * 12).truncatingRemainder(dividingBy: 12), k = place < 0 ? place + 12 : place
                return min(1, max(0, light - saturation * min(light, 1 - light) * max(-1, min(k - 3, 9 - k, 1))))
            }
            return RGBA(red: channel(0), green: channel(8), blue: channel(4), alpha: alpha)
        default: return nil
        }
    }

    /// The colour names of CSS.
    private static let names: [String: String] = {
        let list = """
        aliceblue F0F8FF antiquewhite FAEBD7 aqua 00FFFF aquamarine 7FFFD4 azure F0FFFF beige F5F5DC bisque FFE4C4 black 000000 blanchedalmond FFEBCD \
        blue 0000FF blueviolet 8A2BE2 brown A52A2A burlywood DEB887 cadetblue 5F9EA0 chartreuse 7FFF00 chocolate D2691E coral FF7F50 cornflowerblue 6495ED \
        cornsilk FFF8DC crimson DC143C cyan 00FFFF darkblue 00008B darkcyan 008B8B darkgoldenrod B8860B darkgray A9A9A9 darkgreen 006400 darkgrey A9A9A9 \
        darkkhaki BDB76B darkmagenta 8B008B darkolivegreen 556B2F darkorange FF8C00 darkorchid 9932CC darkred 8B0000 darksalmon E9967A darkseagreen 8FBC8F \
        darkslateblue 483D8B darkslategray 2F4F4F darkslategrey 2F4F4F darkturquoise 00CED1 darkviolet 9400D3 deeppink FF1493 deepskyblue 00BFFF \
        dimgray 696969 dimgrey 696969 dodgerblue 1E90FF firebrick B22222 floralwhite FFFAF0 forestgreen 228B22 fuchsia FF00FF gainsboro DCDCDC \
        ghostwhite F8F8FF gold FFD700 goldenrod DAA520 gray 808080 green 008000 greenyellow ADFF2F grey 808080 honeydew F0FFF0 hotpink FF69B4 \
        indianred CD5C5C indigo 4B0082 ivory FFFFF0 khaki F0E68C lavender E6E6FA lavenderblush FFF0F5 lawngreen 7CFC00 lemonchiffon FFFACD lightblue ADD8E6 \
        lightcoral F08080 lightcyan E0FFFF lightgoldenrodyellow FAFAD2 lightgray D3D3D3 lightgreen 90EE90 lightgrey D3D3D3 lightpink FFB6C1 \
        lightsalmon FFA07A lightseagreen 20B2AA lightskyblue 87CEFA lightslategray 778899 lightslategrey 778899 lightsteelblue B0C4DE lightyellow FFFFE0 \
        lime 00FF00 limegreen 32CD32 linen FAF0E6 magenta FF00FF maroon 800000 mediumaquamarine 66CDAA mediumblue 0000CD mediumorchid BA55D3 \
        mediumpurple 9370DB mediumseagreen 3CB371 mediumslateblue 7B68EE mediumspringgreen 00FA9A mediumturquoise 48D1CC mediumvioletred C71585 \
        midnightblue 191970 mintcream F5FFFA mistyrose FFE4E1 moccasin FFE4B5 navajowhite FFDEAD navy 000080 oldlace FDF5E6 olive 808000 olivedrab 6B8E23 \
        orange FFA500 orangered FF4500 orchid DA70D6 palegoldenrod EEE8AA palegreen 98FB98 paleturquoise AFEEEE palevioletred DB7093 papayawhip FFEFD5 \
        peachpuff FFDAB9 peru CD853F pink FFC0CB plum DDA0DD powderblue B0E0E6 purple 800080 rebeccapurple 663399 red FF0000 rosybrown BC8F8F \
        royalblue 4169E1 saddlebrown 8B4513 salmon FA8072 sandybrown F4A460 seagreen 2E8B57 seashell FFF5EE sienna A0522D silver C0C0C0 skyblue 87CEEB \
        slateblue 6A5ACD slategray 708090 slategrey 708090 snow FFFAFA springgreen 00FF7F steelblue 4682B4 tan D2B48C teal 008080 thistle D8BFD8 \
        tomato FF6347 transparent 00000000 turquoise 40E0D0 violet EE82EE wheat F5DEB3 white FFFFFF whitesmoke F5F5F5 yellow FFFF00 yellowgreen 9ACD32
        """
        let words = list.split(separator: " ").map(String.init)
        return Dictionary(uniqueKeysWithValues: stride(from: 0, to: words.count - 1, by: 2).map { (words[$0], words[$0 + 1]) })
    }()
}

/// The rules in the `style` elements of an SVG file. Only plain selectors count: an element, a class, an ID, or an element with a class or ID.
struct SVGStyleSheet {
    private struct Rule {
        let element: Substring?, mark: Substring?
        let isID: Bool
        let looks: [String: String]
        var weight: Int { (isID ? 100 : mark == nil ? 0 : 10) + (element == nil ? 0 : 1) }
    }

    private var rules: [Rule] = []

    init(_ root: SVGNode) {
        var css = ""
        var open = [root]
        while let node = open.popLast() {
            for part in node.content {
                switch part {
                case let .node(child): open.append(child)
                case let .text(text): if node.localName == "style" { css += text.value }
                }
            }
        }
        while let start = css.range(of: "/*") {
            css.removeSubrange(start.lowerBound ..< (css.range(of: "*/", range: start.upperBound ..< css.endIndex)?.upperBound ?? css.endIndex))
        }
        for block in css.split(separator: "}") {
            let parts = block.split(separator: "{", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            let looks = Self.declarations(String(parts[1]))
            for selector in parts[0]
                .split(separator: ",") { if let rule = Self.rule(selector.trimmingCharacters(in: .whitespacesAndNewlines), looks) { rules.append(rule) } }
        }
        // Later rules win over earlier ones of the same weight.
        rules = rules.enumerated().sorted { ($0.element.weight, $0.offset) < ($1.element.weight, $1.offset) }.map(\.element)
    }

    private static func rule(_ selector: String, _ looks: [String: String]) -> Rule? {
        guard !selector.isEmpty, !selector.contains(where: { " >+~:[]@".contains($0) || $0.isNewline }) else { return nil }
        let place = selector.firstIndex { $0 == "." || $0 == "#" }
        let element = selector[..<(place ?? selector.endIndex)], mark = place.map { selector[selector.index(after: $0)...] }
        if let mark, mark.isEmpty || mark.contains(where: { $0 == "." || $0 == "#" }) { return nil }
        return Rule(element: element.isEmpty || element == "*" ? nil : element, mark: mark, isID: place.map { selector[$0] == "#" } ?? false, looks: looks)
    }

    static func declarations(_ text: String) -> [String: String] {
        var looks: [String: String] = [:]
        for rule in text.split(separator: ";") {
            let parts = rule.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if parts.count == 2 { looks[parts[0]] = parts[1].replacing("!important", with: "").trimmingCharacters(in: .whitespaces) }
        }
        return looks
    }

    /// Everything that says what an element looks like: its attributes, then the rules, then its own `style`.
    func looks(of node: SVGNode) -> [String: String] {
        var looks = node.attributes
        let classes = (node.attributes["class"] ?? "").split(whereSeparator: \.isWhitespace), id = node.attributes["id"].map { Substring($0) }
        for rule in rules {
            guard rule.element == nil || rule.element == node.localName else { continue }
            if let mark = rule.mark, rule.isID ? id != mark : !classes.contains(mark) { continue }
            looks.merge(rule.looks) { $1 }
        }
        if let own = node.attributes["style"] { looks.merge(Self.declarations(own)) { $1 } }
        return looks
    }
}
