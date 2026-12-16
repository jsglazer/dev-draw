import DevDrawCore
import Testing

struct RotatedRectTests {
    @Test("Points are tested in the rectangle's own frame", arguments: [
        (0.0, 10.0, 10.0, true), (0, 109, 10, true), (0, 111, 10, false), (0, 50, 31, false),
        (90, 50, 60, true), (90, 50, -30, true), (90, 10, 15, false), (90, 50, 69, true), (90, 50, 71, false),
        (45, 85, 50, true), (45, 85, -20, false), (-45, 85, -20, true), (360, 109, 10, true),
    ])
    func contains(degrees: Double, x: Double, y: Double, expected: Bool) {
        #expect(RotatedRect(x: 0, y: 0, width: 110, height: 30, degrees: degrees).contains(x: x, y: y) == expected)
    }
}
