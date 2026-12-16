/// The outlines of an OpenType font with PostScript curves.
enum CFFTable {
    /// Returns the table with a `FontBBox` of four zeros and the same length.
    ///
    /// Where a font has no ascent and descent, Core Text takes them from this box, so `FontFile.withoutLineMetrics` has to clear it too. A table that
    /// cannot be read comes back unchanged.
    static func withoutBounds(_ table: [UInt8]) -> [UInt8] {
        // Header, index of names, index with the one dictionary that describes the font.
        guard table.count > 4, let names = index(in: table, at: Int(table[2])), let fonts = index(in: table, at: names.end), let dictionary = fonts.first,
              let box = operands(of: 5, in: table, dictionary) else { return table }
        var new = table
        new.replaceSubrange(box, with: zeros(box.count))
        return new
    }

    /// Four zeros in exactly as many bytes: three short ones and a decimal number with as many digits as it takes.
    private static func zeros(_ count: Int) -> [UInt8] {
        let zero: UInt8 = 139
        return count == 4 ? [zero, zero, zero, zero] : [zero, zero, zero, 30] + [UInt8](repeating: 0, count: count - 5) + [0x0F]
    }

    private static func index(in table: [UInt8], at start: Int) -> (first: Range<Int>?, end: Int)? {
        func integer(_ offset: Int, _ length: Int) -> Int? {
            guard offset >= 0, offset + length <= table.count else { return nil }
            return table[offset ..< offset + length].reduce(0) { $0 << 8 | Int($1) }
        }
        guard let count = integer(start, 2) else { return nil }
        guard count > 0 else { return (nil, start + 2) }
        guard let size = integer(start + 2, 1), (1 ... 4).contains(size) else { return nil }
        // Offsets count from the byte before the data.
        let base = start + 2 + (count + 1) * size
        guard let first = integer(start + 3, size), let second = integer(start + 3 + size, size), let last = integer(start + 3 + count * size, size),
              first >= 1, first <= second, second <= last, base + last <= table.count else { return nil }
        return (base + first ..< base + second, base + last)
    }

    /// Where the numbers in front of an operator are.
    private static func operands(of wanted: UInt8, in table: [UInt8], _ dictionary: Range<Int>) -> Range<Int>? {
        var position = dictionary.lowerBound, start = position, count = 0
        while position < dictionary.upperBound {
            let byte = table[position]
            switch byte {
            case 0 ... 21:
                if byte == wanted { return count == 4 && position - start >= 4 ? start ..< position : nil }
                position += byte == 12 ? 2 : 1
                (start, count) = (position, 0)
                continue
            case 28: position += 3
            case 29: position += 5
            case 30:
                // Two digits to a byte, up to a half byte of F.
                repeat { position += 1 } while position < dictionary.upperBound && table[position] & 0xF != 0xF
                position += 1
            case 247 ... 254: position += 2
            default: position += 1
            }
            count += 1
        }
        return nil
    }
}
