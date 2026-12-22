import CoreGraphics
import Foundation

/// The `d` attribute of an SVG path.
enum SVGPathData {
    /// As far as it can be read. After a mistake the rest is left out, as browsers do.
    static func path(_ text: String) -> CGPath { // swiftlint:disable:this cyclomatic_complexity function_body_length
        var reader = Reader(text)
        let path = CGMutablePath()
        var command: UInt8 = 0
        var start = CGPoint.zero, current = CGPoint.zero
        // The last handle, which `S` and `T` mirror.
        var cubic: CGPoint?, quadratic: CGPoint?

        while let next = reader.command(after: command) {
            if path.isEmpty, next | 0x20 != UInt8(ascii: "m") { break }
            command = next
            let isRelative = command >= UInt8(ascii: "a"), base = isRelative ? current : .zero
            func point() -> CGPoint? {
                guard let x = reader.number(), let y = reader.number() else { return nil }
                return CGPoint(x: base.x + x, y: base.y + y)
            }
            func mirrored(_ handle: CGPoint?) -> CGPoint { handle.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current }
            var newCubic: CGPoint?, newQuadratic: CGPoint?
            switch command | 0x20 {
            case UInt8(ascii: "m"):
                guard let to = point() else { return path }
                path.move(to: to)
                (start, current) = (to, to)
                // More pairs after the first are lines.
                command = isRelative ? UInt8(ascii: "l") : UInt8(ascii: "L")
            case UInt8(ascii: "l"):
                guard let to = point() else { return path }
                path.addLine(to: to)
                current = to
            case UInt8(ascii: "h"):
                guard let x = reader.number() else { return path }
                current.x = base.x + x
                path.addLine(to: current)
            case UInt8(ascii: "v"):
                guard let y = reader.number() else { return path }
                current.y = base.y + y
                path.addLine(to: current)
            case UInt8(ascii: "c"), UInt8(ascii: "s"):
                guard let first = command | 0x20 == UInt8(ascii: "c") ? point() : mirrored(cubic), let second = point(), let to = point() else { return path }
                path.addCurve(to: to, control1: first, control2: second)
                (current, newCubic) = (to, second)
            case UInt8(ascii: "q"), UInt8(ascii: "t"):
                guard let handle = command | 0x20 == UInt8(ascii: "q") ? point() : mirrored(quadratic), let to = point() else { return path }
                path.addQuadCurve(to: to, control: handle)
                (current, newQuadratic) = (to, handle)
            case UInt8(ascii: "a"):
                guard let rx = reader.number(), let ry = reader.number(), let turn = reader.number(), let isLarge = reader.flag(),
                      let sweeps = reader.flag(), let to = point() else { return path }
                addArc(to: path, from: current, to: to, radii: CGSize(width: abs(rx), height: abs(ry)), turn: turn * .pi / 180, isLarge, sweeps)
                current = to
            case UInt8(ascii: "z"):
                path.closeSubpath()
                current = start
            default: return path
            }
            (cubic, quadratic) = (newCubic, newQuadratic)
        }
        return path
    }

    /// Finds the middle of the ellipse from the two ends, as the SVG standard describes it (appendix B.2.4).
    private static func addArc( // swiftlint:disable:this function_parameter_count
        to path: CGMutablePath, from: CGPoint, to: CGPoint, radii: CGSize, turn: Double, _ isLarge: Bool, _ sweeps: Bool,
    ) {
        guard from != to else { return }
        guard radii.width > 0, radii.height > 0 else { return path.addLine(to: to) }
        let half = CGPoint(x: (from.x - to.x) / 2, y: (from.y - to.y) / 2)
        let x = cos(turn) * half.x + sin(turn) * half.y, y = -sin(turn) * half.x + cos(turn) * half.y
        var rx = radii.width, ry = radii.height
        // Radii that are too small to reach grow until they do.
        let reach = x * x / (rx * rx) + y * y / (ry * ry)
        if reach > 1 { (rx, ry) = (rx * reach.squareRoot(), ry * reach.squareRoot()) }
        let below = rx * rx * y * y + ry * ry * x * x
        let factor = (max(0, rx * rx * ry * ry - below) / below).squareRoot() * (isLarge == sweeps ? -1 : 1)
        let cx = factor * rx * y / ry, cy = -factor * ry * x / rx
        let start = atan2((y - cy) / ry, (x - cx) / rx), end = atan2((-y - cy) / ry, (-x - cx) / rx)
        var angle = end - start
        if sweeps, angle < 0 { angle += 2 * .pi } else if !sweeps, angle > 0 { angle -= 2 * .pi }
        let middle = CGPoint(x: cos(turn) * cx - sin(turn) * cy + (from.x + to.x) / 2, y: sin(turn) * cx + cos(turn) * cy + (from.y + to.y) / 2)
        let matrix = CGAffineTransform(translationX: middle.x, y: middle.y).rotated(by: turn).scaledBy(x: rx, y: ry)
        let count = max(1, Int((abs(angle) / (.pi / 2)).rounded(.up)))
        let step = angle / Double(count), handle = 4.0 / 3 * tan(step / 4)
        for index in 0 ..< count {
            let a = start + Double(index) * step, b = a + step
            path.addCurve(
                to: index == count - 1 ? to : CGPoint(x: cos(b), y: sin(b)).applying(matrix),
                control1: CGPoint(x: cos(a) - handle * sin(a), y: sin(a) + handle * cos(a)).applying(matrix),
                control2: CGPoint(x: cos(b) + handle * sin(b), y: sin(b) - handle * cos(b)).applying(matrix),
            )
        }
    }

    private struct Reader {
        private let bytes: [UInt8]
        private var position = 0

        init(_ text: String) { bytes = Array(text.utf8) }

        private var peek: UInt8? { position < bytes.count ? bytes[position] : nil }

        private mutating func skip() { while let byte = peek, byte == UInt8(ascii: ",") || byte == 0x20 || (0x09 ... 0x0D).contains(byte) { position += 1 } }

        /// The next command letter, or the one before again if numbers follow.
        mutating func command(after last: UInt8) -> UInt8? {
            skip()
            guard let byte = peek else { return nil }
            if (byte | 0x20) >= UInt8(ascii: "a"), (byte | 0x20) <= UInt8(ascii: "z") {
                position += 1
                return byte
            }
            return last == 0 || last | 0x20 == UInt8(ascii: "z") ? nil : last
        }

        /// The flags of an arc may stand together without a space, as in `a1 1 0 011 1`.
        mutating func flag() -> Bool? {
            skip()
            guard let byte = peek, byte == UInt8(ascii: "0") || byte == UInt8(ascii: "1") else { return nil }
            position += 1
            return byte == UInt8(ascii: "1")
        }

        mutating func number() -> Double? {
            skip()
            let start = position
            func isDigit(_ byte: UInt8?) -> Bool { byte.map { (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains($0) } ?? false }
            func isSign(_ byte: UInt8?) -> Bool { byte == UInt8(ascii: "-") || byte == UInt8(ascii: "+") }
            if isSign(peek) { position += 1 }
            while isDigit(peek) { position += 1 }
            if peek == UInt8(ascii: ".") {
                position += 1
                while isDigit(peek) { position += 1 }
            }
            if let byte = peek, byte | 0x20 == UInt8(ascii: "e") {
                let sign = position + 1 < bytes.count && isSign(bytes[position + 1]) ? 1 : 0
                if position + 1 + sign < bytes.count, isDigit(bytes[position + 1 + sign]) {
                    position += 1 + sign
                    while isDigit(peek) { position += 1 }
                }
            }
            let value = Double(String(decoding: bytes[start ..< position], as: UTF8.self))
            return value.flatMap { $0.isFinite && abs($0) < 1e9 ? $0 : nil }
        }
    }
}
