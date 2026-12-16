/// One equation found in a label. Ranges count UTF-16 units of the label source, and `range` includes the dollar signs.
public struct Equation: Hashable, Sendable {
    public let range: Range<Int>
    /// The LaTeX to typeset: the text between the dollar signs, with variables replaced by their values and every bare `%` escaped.
    public let latex: String
    public let isDisplay: Bool
}

/// How a stretch of label text is drawn.
public struct RunStyle: OptionSet, Hashable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let bold = RunStyle(rawValue: 1 << 0)
    public static let italic = RunStyle(rawValue: 1 << 1)
    public static let code = RunStyle(rawValue: 1 << 2)
    public static let link = RunStyle(rawValue: 1 << 3)
    /// A Markdown marker, visible only in the paragraph being edited.
    public static let marker = RunStyle(rawValue: 1 << 4)
    /// LaTeX source shown in place of its equation.
    public static let mathSource = RunStyle(rawValue: 1 << 5)
    /// Source of an equation that does not parse.
    public static let mathError = RunStyle(rawValue: 1 << 6)
    /// Stands in for a variable that has no value.
    public static let missing = RunStyle(rawValue: 1 << 7)
}

/// What a source line is. Each source line is one paragraph.
public enum LineKind: Hashable, Sendable {
    case body
    case heading(level: Int)
    case bullet(level: Int)
    case numbered(level: Int, digits: Int)

    public var isList: Bool {
        switch self {
        case .bullet, .numbered: true
        case .body, .heading: false
        }
    }
}

/// A line of the source. A display equation that spans several source lines belongs to the one line it starts on.
public struct SourceLine: Equatable, Sendable {
    /// Without the trailing line break.
    public let range: Range<Int>
    /// Where the text starts, after any indent and `#`, `-` or `1.` marker.
    public let contentStart: Int
    public let kind: LineKind
}

/// Markers that surround some text, such as the two `**` of a bold phrase.
struct MarkerPair: Equatable {
    let open: Range<Int>
    let close: Range<Int>
}

/// A label's source, taken apart. This is the only place label text is interpreted.
///
/// The order of the steps is fixed: find equations (and code spans, which hide dollar signs), resolve variables for where
/// they are, take the equations out, then parse Markdown. Markdown therefore never sees the inside of an equation or the value of a variable.
public struct ParsedLabel: Equatable, Sendable {
    public let source: String
    public let equations: [Equation]
    /// The variables outside equations.
    public let variables: [VariableReference]
    /// The names of all variables, also those inside equations.
    public let variableKeys: Set<String>
    public let lines: [SourceLine]
    let units: [UInt16]
    /// One entry for each source unit.
    let styles: [RunStyle]
    let isMarker: [Bool]
    let pairs: [MarkerPair]

    /// Parses a label. The stored `source` is the normalised text.
    public init(_ text: String, _ values: LabelVariables = .none) throws(LabelError) {
        let length = text.utf16.count
        guard length <= LabelLimits.maxLabelLength else { throw .tooLong(length: length, limit: LabelLimits.maxLabelLength) }
        source = LabelSource.normalized(text)
        let units = Array(source.utf16)
        self.units = units

        var spans = SpanScanner.scan(units)
        let references = VariableReference.find(in: units, values)
        variableKeys = Set(references.map(\.key))
        var rest = references[...]
        var outside: [VariableReference] = []
        equations = spans.equations.map { span in
            while let next = rest.first, next.range.lowerBound < span.range.lowerBound { outside.append(next); rest.removeFirst() }
            let inset = span.isDisplay ? 2 : 1
            let inner = span.range.lowerBound + inset ..< span.range.upperBound - inset
            var latex = ""
            var position = inner.lowerBound
            while let next = rest.first, next.range.lowerBound < span.range.upperBound {
                latex += String(decoding: units[position ..< next.range.lowerBound], as: UTF16.self) + next.latex
                position = next.range.upperBound
                rest.removeFirst()
            }
            latex += String(decoding: units[position ..< inner.upperBound], as: UTF16.self)
            return Equation(range: span.range, latex: MathText.escapingPercents(latex), isDisplay: span.isDisplay)
        }
        variables = outside + rest
        spans.variables = variables.map(\.range)
        var markdown = MarkdownParser(units: units, spans: spans)
        markdown.parse()
        lines = markdown.lines
        styles = markdown.styles
        isMarker = markdown.isMarker
        pairs = markdown.pairs
    }

    /// The line holding a source position. The line break belongs to the line before it.
    public func lineIndex(at position: Int) -> Int {
        var low = 0
        var high = lines.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if lines[middle].range.lowerBound <= position { low = middle } else { high = middle - 1 }
        }
        return low
    }
}

enum MathText {
    /// A bare `%` starts a LaTeX comment and would hide the rest of the equation, so it is always drawn as a percent sign.
    static func escapingPercents(_ latex: String) -> String {
        guard latex.utf8.contains(UInt8(ascii: "%")) else { return latex }
        var out = ""
        var escaped = false
        for character in latex.unicodeScalars {
            if character == "%", !escaped { out += "\\" }
            out.unicodeScalars.append(character)
            escaped = character == "\\" && !escaped
        }
        return out
    }
}
