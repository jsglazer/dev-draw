/// The characters label parsing cares about, as UTF-16 units.
enum Ascii {
    static let newline: UInt16 = 0x0A
    static let space: UInt16 = 0x20
    static let hash: UInt16 = 0x23
    static let dollar: UInt16 = 0x24
    static let openParen: UInt16 = 0x28
    static let closeParen: UInt16 = 0x29
    static let star: UInt16 = 0x2A
    static let plus: UInt16 = 0x2B
    static let minus: UInt16 = 0x2D
    static let dot: UInt16 = 0x2E
    static let openBracket: UInt16 = 0x5B
    static let backslash: UInt16 = 0x5C
    static let closeBracket: UInt16 = 0x5D
    static let underscore: UInt16 = 0x5F
    static let backtick: UInt16 = 0x60

    static func isDigit(_ unit: UInt16) -> Bool { (0x30 ... 0x39).contains(unit) }

    static func isPunctuation(_ unit: UInt16) -> Bool {
        (0x21 ... 0x2F).contains(unit) || (0x3A ... 0x40).contains(unit) || (0x5B ... 0x60).contains(unit) || (0x7B ... 0x7E).contains(unit)
    }

    static func isBlank(_ unit: UInt16) -> Bool { unit == space || unit == newline || unit == 0xA0 }
}

/// The parts of a label that Markdown must not look inside.
struct ProtectedSpans: Equatable {
    struct EquationSpan: Equatable {
        let range: Range<Int>
        let isDisplay: Bool
    }

    struct CodeSpan: Equatable {
        let range: Range<Int>
        let fence: Int
    }

    var equations: [EquationSpan] = []
    var codes: [CodeSpan] = []
    /// Positions of backslashes that escape the next character.
    var escapes: [Int] = []
    /// Variables outside equations.
    var variables: [Range<Int>] = []
}

/// Finds equations, code spans and backslash escapes in one pass from left to right, so whichever starts first wins.
///
/// An inline equation stays on one line. Its opening `$` must touch the equation, its closing `$` must touch it too and not be followed by a digit.
/// That leaves prices such as `$100` alone. A display equation, `$$…$$`, may span lines.
/// A failed search for a closing mark is remembered, so the scan stays linear in the length of the label.
struct SpanScanner {
    private let units: [UInt16]
    private var spans = ProtectedSpans()
    private var position = 0
    private var displayCanClose = true
    private var codeFailedUntil: [Int: Int] = [:]

    static func scan(_ units: [UInt16]) -> ProtectedSpans {
        var scanner = SpanScanner(units: units)
        scanner.run()
        return scanner.spans
    }

    private mutating func run() {
        while position < units.count {
            switch units[position] {
            case Ascii.backslash:
                if let next = unit(position + 1), Ascii.isPunctuation(next) {
                    spans.escapes.append(position)
                    position += 2
                } else {
                    position += 1
                }
            case Ascii.backtick: scanCode()
            case Ascii.dollar: scanEquation()
            default: position += 1
            }
        }
    }

    private func unit(_ index: Int) -> UInt16? { units.indices.contains(index) ? units[index] : nil }

    private func runLength(of character: UInt16, at start: Int) -> Int {
        var end = start
        while unit(end) == character { end += 1 }
        return end - start
    }

    private mutating func scanCode() {
        let start = position
        let fence = runLength(of: Ascii.backtick, at: start)
        position += fence
        guard start >= codeFailedUntil[fence, default: 0] else { return }
        var index = position
        while let next = unit(index), next != Ascii.newline {
            guard next == Ascii.backtick else { index += 1; continue }
            let length = runLength(of: Ascii.backtick, at: index)
            index += length
            if length == fence {
                spans.codes.append(.init(range: start ..< index, fence: fence))
                position = index
                return
            }
        }
        codeFailedUntil[fence] = index
    }

    private mutating func scanEquation() {
        let start = position
        if unit(start + 1) == Ascii.dollar {
            position += 2
            guard displayCanClose else { return }
            if let close = displayClose(from: start + 2) {
                if units[start + 2 ..< close].contains(where: { !Ascii.isBlank($0) }) {
                    spans.equations.append(.init(range: start ..< close + 2, isDisplay: true))
                    position = close + 2
                }
            } else {
                displayCanClose = false
            }
            return
        }
        position += 1
        guard let first = unit(position), !Ascii.isBlank(first) else { return }
        if let close = inlineClose(from: position) {
            spans.equations.append(.init(range: start ..< close + 1, isDisplay: false))
            position = close + 1
        }
    }

    private func displayClose(from start: Int) -> Int? {
        var index = start
        while index + 1 < units.count {
            if units[index] == Ascii.backslash { index += 2; continue }
            if units[index] == Ascii.dollar, units[index + 1] == Ascii.dollar { return index }
            index += 1
        }
        return nil
    }

    /// The first bare `$` decides: an equation cannot contain one, so if it cannot close, the opening `$` is an ordinary dollar sign.
    private func inlineClose(from start: Int) -> Int? {
        var index = start
        while let next = unit(index), next != Ascii.newline {
            if next == Ascii.backslash, unit(index + 1) != Ascii.newline { index += 2; continue }
            if next == Ascii.dollar {
                let canClose = !Ascii.isBlank(units[index - 1]) && !(unit(index + 1).map(Ascii.isDigit) ?? false)
                return canClose ? index : nil
            }
            index += 1
        }
        return nil
    }
}
