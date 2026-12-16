/// Which parts of a label show their source. Outside editing nothing does.
public struct Reveal: Equatable, Sendable {
    /// The line that shows its Markdown markers.
    public var line: Int?
    /// Indices of the equations that show their LaTeX.
    public var equations: Set<Int>
    /// Indices of the variables that show their name instead of their value.
    public var variables: Set<Int>

    public static let none = Reveal(line: nil, equations: [])

    public init(line: Int?, equations: Set<Int>, variables: Set<Int> = []) {
        self.line = line
        self.equations = equations
        self.variables = variables
    }

    /// The reveal for a cursor. An equation or variable counts as holding the cursor when the cursor is inside it or touches either end,
    /// which is what lets the arrow keys walk into it.
    public init(caret: Int, in label: ParsedLabel) {
        line = label.lineIndex(at: caret)
        func touches(_ range: Range<Int>) -> Bool { range.lowerBound <= caret && caret <= range.upperBound }
        equations = Set(label.equations.indices.filter { touches(label.equations[$0].range) })
        variables = Set(label.variables.indices.filter { touches(label.variables[$0].range) })
    }
}

/// How one displayed paragraph is laid out.
public enum ParagraphKind: Hashable, Sendable {
    case line(LineKind)
    /// A typeset display equation on its own, centred.
    case displayEquation
}

/// The text that is actually laid out, and how it corresponds to the source.
///
/// The editor, the canvas and every exporter lay out this one value. Positions on both sides count UTF-16 units.
public struct ComposedLabel: Equatable, Sendable {
    public enum Content: Equatable, Sendable {
        /// Text with the same length as its source.
        case text(RunStyle)
        /// One attachment character standing for an equation, by index into `ParsedLabel.equations`.
        case equation(Int)
        /// The value of a variable, by index into `ParsedLabel.variables`. It is selected and replaced as a whole.
        case variable(Int, RunStyle)
        /// A line break that is not in the source, before or after a display equation.
        case insertedBreak
        /// An invisible character that is not in the source, on an otherwise empty line. Without it the text system would set that line in a font and
        /// height of its own, different on each platform.
        case anchor
    }

    public struct Piece: Equatable, Sendable {
        public let source: Range<Int>
        public let display: Range<Int>
        public let content: Content
    }

    public struct Paragraph: Equatable, Sendable {
        /// Includes the trailing line break, if any.
        public let display: Range<Int>
        public let kind: ParagraphKind
    }

    public static let attachment: UInt16 = 0xFFFC
    /// Zero-width space.
    static let anchor: UInt16 = 0x200B

    public let label: ParsedLabel
    public let reveal: Reveal
    public let text: String
    public let length: Int
    public let pieces: [Piece]
    public let paragraphs: [Paragraph]

    /// - Parameter canTypeset: whether an equation parses. One that does not shows its source, marked as an error.
    public init(_ label: ParsedLabel, reveal: Reveal = .none, canTypeset: (Equation) -> Bool) {
        var composer = Composer(label: label, reveal: reveal, canTypeset: canTypeset)
        composer.run()
        self.label = label
        self.reveal = reveal
        text = String(decoding: composer.text, as: UTF16.self)
        length = composer.text.count
        pieces = composer.pieces
        paragraphs = composer.paragraphs
    }

    // MARK: Display to source

    /// Where a cursor in the displayed text sits in the source.
    ///
    /// Where hidden markers leave a choice, a cursor at the start or end of a line lands next to the line's text edge, and any other stays with the
    /// character before it.
    public func sourcePosition(ofCaret position: Int) -> Int {
        guard !pieces.isEmpty else { return position <= 0 ? 0 : label.units.count }
        let caret = min(max(position, 0), length)
        let before = caret > 0 ? sourceEnd(ofUnit: caret - 1) : 0
        let after = caret < length ? sourceStart(ofUnit: caret) : label.units.count
        guard before < after else { return before }
        let line = label.lines[label.lineIndex(at: before)]
        let isAtLineStart = before <= line.contentStart
        let isAtLineEnd = after >= line.range.upperBound
        return isAtLineStart || isAtLineEnd ? min(after, line.range.upperBound) : before
    }

    /// The source a displayed selection stands for. Hidden markers are included only when everything they apply to is.
    public func sourceRange(of range: Range<Int>) -> Range<Int> {
        let display = range.clamped(to: 0 ..< length)
        guard !display.isEmpty else {
            let caret = sourcePosition(ofCaret: range.lowerBound)
            return caret ..< caret
        }
        let start = sourceStart(ofUnit: display.lowerBound)
        return includingHiddenMarkers(start ..< max(start, sourceEnd(ofUnit: display.upperBound - 1)))
    }

    private func includingHiddenMarkers(_ range: Range<Int>) -> Range<Int> {
        var result = range
        var changed = true
        while changed {
            changed = false
            for pair in label.pairs where reveal.line != label.lineIndex(at: pair.open.lowerBound) {
                guard result.lowerBound <= pair.open.upperBound, result.upperBound >= pair.close.lowerBound else { continue }
                let wider = min(result.lowerBound, pair.open.lowerBound) ..< max(result.upperBound, pair.close.upperBound)
                if wider != result { result = wider; changed = true }
            }
        }
        // A selection that takes a whole line and goes on into the next also takes the line's hidden `#` or `-`.
        let index = label.lineIndex(at: result.lowerBound)
        let line = label.lines[index]
        if index != reveal.line, result.lowerBound == line.contentStart, result.upperBound > line.range.upperBound || result.upperBound == label.units.count {
            result = line.range.lowerBound ..< result.upperBound
        }
        return result
    }

    private func sourceStart(ofUnit unit: Int) -> Int {
        let piece = pieces[pieceIndex(containing: unit)]
        if case .text = piece.content { return piece.source.lowerBound + unit - piece.display.lowerBound }
        return piece.source.lowerBound
    }

    private func sourceEnd(ofUnit unit: Int) -> Int {
        let piece = pieces[pieceIndex(containing: unit)]
        if case .text = piece.content { return piece.source.lowerBound + unit - piece.display.lowerBound + 1 }
        return piece.source.upperBound
    }

    private func pieceIndex(containing unit: Int) -> Int {
        var low = 0
        var high = pieces.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if pieces[middle].display.lowerBound <= unit { low = middle } else { high = middle - 1 }
        }
        return low
    }

    // MARK: Source to display

    /// Where a source position appears. A position inside something hidden appears at the next thing shown.
    public func displayPosition(of sourcePosition: Int) -> Int {
        var fallback = 0
        for piece in pieces where !piece.source.isEmpty {
            if sourcePosition < piece.source.lowerBound { return fallback }
            if case .text = piece.content {
                if sourcePosition <= piece.source.upperBound {
                    return piece.display.lowerBound + sourcePosition - piece.source.lowerBound
                }
            } else if sourcePosition < piece.source.upperBound {
                return piece.display.lowerBound
            }
            fallback = piece.display.upperBound
        }
        return fallback
    }

    public func displayRange(of source: Range<Int>) -> Range<Int> {
        let start = displayPosition(of: source.lowerBound)
        return start ..< max(start, displayPosition(of: source.upperBound))
    }
}

/// Builds the displayed text one source unit at a time.
private struct Composer {
    let label: ParsedLabel
    let reveal: Reveal
    let isTypeset: [Bool]
    var text: [UInt16] = []
    var pieces: [ComposedLabel.Piece] = []
    var paragraphs: [ComposedLabel.Paragraph] = []
    /// The variables that show their value, by where they start.
    private let variables: [Int: Int]
    /// Spaces directly before or after a typeset display equation.
    private var besideDisplayEquation: [Bool]
    private var paragraphStart = 0
    private var nextEquation = 0

    private static let bullet: UInt16 = 0x2022
    private static let tab: UInt16 = 0x09

    init(label: ParsedLabel, reveal: Reveal, canTypeset: (Equation) -> Bool) {
        self.label = label
        self.reveal = reveal
        isTypeset = label.equations.indices.map { !reveal.equations.contains($0) && canTypeset(label.equations[$0]) }
        let shown = label.variables.indices.filter { !reveal.variables.contains($0) }
        variables = Dictionary(uniqueKeysWithValues: shown.map { (label.variables[$0].range.lowerBound, $0) })
        besideDisplayEquation = Array(repeating: false, count: label.units.count)
        for (index, equation) in label.equations.enumerated() where equation.isDisplay && isTypeset[index] {
            var before = equation.range.lowerBound - 1
            while before >= 0, label.units[before] == Ascii.space { besideDisplayEquation[before] = true; before -= 1 }
            var after = equation.range.upperBound
            while after < label.units.count, label.units[after] == Ascii.space { besideDisplayEquation[after] = true; after += 1 }
        }
    }

    mutating func run() {
        for index in label.lines.indices {
            let isLast = index == label.lines.count - 1
            compose(label.lines[index], isActive: reveal.line == index, isLast: isLast)
        }
    }

    private mutating func compose(_ line: SourceLine, isActive: Bool, isLast: Bool) {
        let kind = ParagraphKind.line(line.kind)
        var position = line.range.lowerBound
        var needsBreak = false
        while position < line.range.upperBound {
            if nextEquation < label.equations.count, label.equations[nextEquation].range.lowerBound == position {
                let index = nextEquation
                let equation = label.equations[index]
                nextEquation += 1
                if !isTypeset[index] {
                    if needsBreak { insertBreak(at: position, kind: .displayEquation); needsBreak = false }
                    composeSource(of: equation, isRevealed: reveal.equations.contains(index), kind: kind)
                } else {
                    if needsBreak || (equation.isDisplay && text.count > paragraphStart) {
                        insertBreak(at: position, kind: needsBreak ? .displayEquation : kind)
                    }
                    append(ComposedLabel.attachment, source: equation.range, content: .equation(index))
                    needsBreak = equation.isDisplay
                }
                position = equation.range.upperBound
                continue
            }
            if isHidden(position, in: line, isActive: isActive) { position += 1; continue }
            if needsBreak { insertBreak(at: position, kind: .displayEquation); needsBreak = false }
            if let index = variables[position] {
                let variable = label.variables[index]
                let style = variable.value == nil ? label.styles[position].union(.missing) : label.styles[position]
                append(Array(variable.text.utf16), source: variable.range, content: .variable(index, style))
                position = variable.range.upperBound
                continue
            }
            let shown = displayedUnit(position, in: line, isActive: isActive)
            append(shown, source: position ..< position + 1, content: .text(style(at: position)))
            position += 1
        }
        if text.count == paragraphStart { append(ComposedLabel.anchor, source: position ..< position, content: .anchor) }
        let lastKind = needsBreak ? .displayEquation : kind
        if isLast {
            paragraphs.append(.init(display: paragraphStart ..< text.count, kind: lastKind))
        } else {
            append(Ascii.newline, source: line.range.upperBound ..< line.range.upperBound + 1, content: .text([]))
            endParagraph(lastKind)
        }
    }

    private mutating func composeSource(of equation: Equation, isRevealed: Bool, kind: ParagraphKind) {
        let style: RunStyle = isRevealed ? .mathSource : [.mathSource, .mathError]
        for position in equation.range {
            append(label.units[position], source: position ..< position + 1, content: .text(style))
            if label.units[position] == Ascii.newline { endParagraph(kind) }
        }
    }

    private func isHidden(_ position: Int, in line: SourceLine, isActive: Bool) -> Bool {
        guard !isActive else { return false }
        if label.isMarker[position] {
            // A list keeps its bullet or number and the gap after it.
            return !(line.kind.isList && position < line.contentStart && !isIndent(position, in: line))
        }
        // Spaces around a display equation would become blank lines of their own.
        return besideDisplayEquation[position]
    }

    private func isIndent(_ position: Int, in line: SourceLine) -> Bool {
        label.units[position] == Ascii.space && position < line.contentStart - 1
    }

    private func displayedUnit(_ position: Int, in line: SourceLine, isActive: Bool) -> UInt16 {
        guard line.kind.isList, position < line.contentStart else { return label.units[position] }
        if position == line.contentStart - 1 { return Self.tab }
        if case .bullet = line.kind, !isActive { return Self.bullet }
        return label.units[position]
    }

    private func style(at position: Int) -> RunStyle {
        label.isMarker[position] && !isListMarker(position) ? label.styles[position].union(.marker) : label.styles[position]
    }

    private func isListMarker(_ position: Int) -> Bool {
        let line = label.lines[label.lineIndex(at: position)]
        return line.kind.isList && position < line.contentStart
    }

    private mutating func insertBreak(at position: Int, kind: ParagraphKind) {
        append(Ascii.newline, source: position ..< position, content: .insertedBreak)
        endParagraph(kind)
    }

    private mutating func endParagraph(_ kind: ParagraphKind) {
        paragraphs.append(.init(display: paragraphStart ..< text.count, kind: kind))
        paragraphStart = text.count
    }

    /// Adds something that stands for its source as a whole.
    private mutating func append(_ units: [UInt16], source: Range<Int>, content: ComposedLabel.Content) {
        guard !units.isEmpty else { return }
        pieces.append(.init(source: source, display: text.count ..< text.count + units.count, content: content))
        text += units
    }

    /// Adds one displayed unit, extending the last piece when it simply continues it.
    private mutating func append(_ unit: UInt16, source: Range<Int>, content: ComposedLabel.Content) {
        let display = text.count ..< text.count + 1
        text.append(unit)
        if case .text = content, let last = pieces.last, last.content == content, last.source.upperBound == source.lowerBound {
            pieces[pieces.count - 1] = .init(source: last.source.lowerBound ..< source.upperBound, display: last.display.lowerBound ..< display.upperBound,
                                             content: content)
        } else {
            pieces.append(.init(source: source, display: display, content: content))
        }
    }
}
