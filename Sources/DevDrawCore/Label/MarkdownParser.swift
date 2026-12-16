/// Parses the Markdown a label supports: bold, italic, inline code, links, headings and lists.
///
/// Every result is stored against source positions, one entry per UTF-16 unit, so hiding or showing a marker never needs a second parse.
struct MarkdownParser {
    private static let maxAddressLength = 2048

    private let units: [UInt16]
    private let spans: ProtectedSpans
    /// Units already claimed by an equation, a code span, an escape, a line marker or a link address.
    private var isClaimed: [Bool]
    private var isVariable: [Bool]

    private(set) var lines: [SourceLine] = []
    private(set) var styles: [RunStyle]
    private(set) var isMarker: [Bool]
    private(set) var pairs: [MarkerPair] = []

    init(units: [UInt16], spans: ProtectedSpans) {
        self.units = units
        self.spans = spans
        isClaimed = Array(repeating: false, count: units.count)
        isVariable = isClaimed
        isMarker = isClaimed
        styles = Array(repeating: [], count: units.count)
    }

    mutating func parse() {
        claimProtectedSpans()
        splitLines()
        for line in lines {
            parseLinks(in: line.contentStart ..< line.range.upperBound)
            parseEmphasis(in: line.contentStart ..< line.range.upperBound)
        }
    }

    // MARK: Protected spans

    private mutating func claimProtectedSpans() {
        for equation in spans.equations { claim(equation.range) }
        for code in spans.codes {
            claim(code.range)
            addStyle(.code, to: code.range)
            let inner = code.range.lowerBound + code.fence ..< code.range.upperBound - code.fence
            addPair(open: code.range.lowerBound ..< inner.lowerBound, close: inner.upperBound ..< code.range.upperBound)
        }
        // The only Markdown character that a name can hold is the underscore, which does nothing between letters.
        for index in spans.variables.joined() { isVariable[index] = true }
        for escape in spans.escapes {
            claim(escape ..< escape + 2)
            addPair(open: escape ..< escape + 1, close: escape + 2 ..< escape + 2)
        }
    }

    private mutating func claim(_ range: Range<Int>) { for index in range { isClaimed[index] = true } }

    private mutating func addStyle(_ style: RunStyle, to range: Range<Int>) { for index in range { styles[index].insert(style) } }

    private mutating func addPair(open: Range<Int>, close: Range<Int>) {
        pairs.append(MarkerPair(open: open, close: close))
        for index in open { isMarker[index] = true }
        for index in close { isMarker[index] = true }
    }

    // MARK: Lines

    private mutating func splitLines() {
        var start = 0
        // Indents of the list items this line could be nested under.
        var listIndents: [Int] = []
        for index in 0 ... units.count where index == units.count || (units[index] == Ascii.newline && !isClaimed[index]) {
            addLine(start ..< index, listIndents: &listIndents)
            start = index + 1
        }
    }

    private mutating func addLine(_ range: Range<Int>, listIndents: inout [Int]) {
        var cursor = range.lowerBound
        while cursor < range.upperBound, units[cursor] == Ascii.space { cursor += 1 }
        let indent = cursor - range.lowerBound
        var kind = LineKind.body
        var contentStart = range.lowerBound

        if let marker = lineMarker(at: cursor, end: range.upperBound) {
            contentStart = marker.end
            switch marker.kind {
            case let .heading(level):
                kind = .heading(level: level)
                listIndents = []
            case .bullet, .numbered:
                while let last = listIndents.last, last >= indent { listIndents.removeLast() }
                let level = min(listIndents.count, 8)
                listIndents.append(indent)
                if case let .numbered(_, digits) = marker.kind { kind = .numbered(level: level, digits: digits) } else { kind = .bullet(level: level) }
            case .body: break
            }
            claim(range.lowerBound ..< contentStart)
            for index in range.lowerBound ..< contentStart { isMarker[index] = true }
        } else {
            listIndents = []
        }
        lines.append(SourceLine(range: range, contentStart: contentStart, kind: kind))
    }

    private func lineMarker(at start: Int, end: Int) -> (kind: LineKind, end: Int)? {
        guard start < end, !isClaimed[start] else { return nil }
        var cursor = start
        switch units[start] {
        case Ascii.hash:
            while cursor < end, units[cursor] == Ascii.hash { cursor += 1 }
            guard cursor - start <= 6, cursor < end, units[cursor] == Ascii.space else { return nil }
            return (.heading(level: cursor - start), cursor + 1)
        case Ascii.minus, Ascii.star, Ascii.plus:
            guard start + 1 < end, units[start + 1] == Ascii.space else { return nil }
            return (.bullet(level: 0), start + 2)
        case let unit where Ascii.isDigit(unit):
            while cursor < end, Ascii.isDigit(units[cursor]) { cursor += 1 }
            let digits = cursor - start
            guard digits <= 9, cursor + 1 < end, units[cursor] == Ascii.dot || units[cursor] == Ascii.closeParen, units[cursor + 1] == Ascii.space
            else { return nil }
            return (.numbered(level: 0, digits: digits), cursor + 2)
        default:
            return nil
        }
    }

    // MARK: Links

    /// `[text](address)`, on one line. The address may hold balanced parentheses but no spaces.
    private mutating func parseLinks(in range: Range<Int>) {
        var openBracket: Int?
        var index = range.lowerBound
        let lastCloseParen = units[range].lastIndex(of: Ascii.closeParen) ?? range.lowerBound
        while index < range.upperBound {
            defer { index += 1 }
            guard !isClaimed[index] else { continue }
            if units[index] == Ascii.openBracket {
                openBracket = index
            } else if units[index] == Ascii.closeBracket, let open = openBracket {
                openBracket = nil
                guard open + 1 < index, index + 2 < lastCloseParen, units[index + 1] == Ascii.openParen,
                      let close = addressEnd(from: index + 2, limit: min(lastCloseParen + 1, index + 2 + Self.maxAddressLength))
                else { continue }
                addStyle(.link, to: open + 1 ..< index)
                addPair(open: open ..< open + 1, close: index ..< close + 1)
                claim(open ..< open + 1)
                claim(index ..< close + 1)
                index = close
            }
        }
    }

    private func addressEnd(from start: Int, limit: Int) -> Int? {
        var depth = 0
        for index in start ..< limit {
            switch units[index] {
            case Ascii.space: return nil
            case Ascii.openParen: depth += 1
            case Ascii.closeParen:
                if depth == 0 { return index > start ? index : nil }
                depth -= 1
            default: break
            }
        }
        return nil
    }

    // MARK: Emphasis

    private struct Delimiter {
        let character: UInt16
        var range: Range<Int>
        let originalLength: Int
        let canOpen: Bool
        let canClose: Bool
        var isActive = true
    }

    /// CommonMark's delimiter rules for `*` and `_`. An equation and a variable count as a letter.
    private mutating func parseEmphasis(in range: Range<Int>) {
        var delimiters = findDelimiters(in: range)
        // For each kind of closer, the first delimiter still worth checking as an opener. Keeps the search linear.
        var searchFloor: [Int: Int] = [:]
        var closer = 0
        while closer < delimiters.count {
            guard delimiters[closer].canClose, delimiters[closer].isActive, !delimiters[closer].range.isEmpty else { closer += 1; continue }
            let current = delimiters[closer]
            let key = Int(current.character) * 6 + (current.canOpen ? 3 : 0) + current.originalLength % 3
            let floor = searchFloor[key, default: 0]
            var opener = closer - 1
            while opener >= floor, !Self.matches(delimiters[opener], current) { opener -= 1 }
            guard opener >= floor else {
                searchFloor[key] = closer
                closer += 1
                continue
            }
            let length = min(2, delimiters[opener].range.count, current.range.count)
            let open = delimiters[opener].range.upperBound - length ..< delimiters[opener].range.upperBound
            let close = current.range.lowerBound ..< current.range.lowerBound + length
            addStyle(length == 2 ? .bold : .italic, to: open.upperBound ..< close.lowerBound)
            addPair(open: open, close: close)
            delimiters[opener].range = delimiters[opener].range.lowerBound ..< open.lowerBound
            delimiters[closer].range = close.upperBound ..< current.range.upperBound
            // Delimiters between the two can no longer match anything.
            for index in opener + 1 ..< closer where delimiters[index].isActive { delimiters[index].isActive = false }
        }
    }

    private static func matches(_ opener: Delimiter, _ closer: Delimiter) -> Bool {
        guard opener.isActive, opener.canOpen, opener.character == closer.character, !opener.range.isEmpty else { return false }
        let isAmbiguous = opener.canClose || closer.canOpen
        let total = opener.originalLength + closer.originalLength
        return !(isAmbiguous && total % 3 == 0 && !(opener.originalLength % 3 == 0 && closer.originalLength % 3 == 0))
    }

    private func findDelimiters(in range: Range<Int>) -> [Delimiter] {
        var found: [Delimiter] = []
        var index = range.lowerBound
        while index < range.upperBound {
            let character = units[index]
            guard !isClaimed[index], character == Ascii.star || character == Ascii.underscore else { index += 1; continue }
            let start = index
            while index < range.upperBound, !isClaimed[index], units[index] == character { index += 1 }
            let before = neighbour(start - 1, in: range)
            let after = neighbour(index, in: range)
            let leftFlanking = after != .blank && (after == .letter || before != .letter)
            let rightFlanking = before != .blank && (before == .letter || after != .letter)
            let isUnderscore = character == Ascii.underscore
            found.append(Delimiter(
                character: character,
                range: start ..< index,
                originalLength: index - start,
                canOpen: leftFlanking && (!isUnderscore || !rightFlanking || before == .punctuation),
                canClose: rightFlanking && (!isUnderscore || !leftFlanking || after == .punctuation),
            ))
        }
        return found
    }

    private enum Neighbour { case blank, punctuation, letter }

    private func neighbour(_ index: Int, in range: Range<Int>) -> Neighbour {
        guard range.contains(index) else { return .blank }
        if Ascii.isBlank(units[index]) { return .blank }
        // Equations, code and link addresses: an equation reads as a letter, the rest by their own character.
        if isVariable[index] || (isClaimed[index] && units[index] == Ascii.dollar) { return .letter }
        return Ascii.isPunctuation(units[index]) ? .punctuation : .letter
    }
}
