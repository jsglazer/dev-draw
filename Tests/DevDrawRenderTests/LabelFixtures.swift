import DevDrawCore
import DevDrawRender
import Foundation
import Testing

/// The fixed labels that every layout test uses. The app's editor tests compile this file too.
struct LabelFixture: Decodable, CustomTestStringConvertible {
    let name: String
    let source: [String]
    let font: String
    let size: Double
    let alignment: String

    static let widths: [Double] = [60, 97.5, 160, 240, 333.3, 600]

    var text: String { source.joined(separator: "\n") }
    var testDescription: String { name }

    var style: LabelStyle {
        get throws {
            guard let font = LabelFont(rawValue: font), let alignment = HorizontalAlignment(rawValue: alignment) else { throw FixtureError.badStyle(name) }
            return LabelStyle(font: font, size: size, alignment: alignment)
        }
    }

    static func load() throws -> [LabelFixture] {
        try JSONDecoder().decode([LabelFixture].self, from: Data(contentsOf: url("labels")))
    }

    static func url(_ name: String) throws -> URL {
        #if SWIFT_PACKAGE
            let found = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")
        #else
            let found = Bundle(for: BundleMarker.self).url(forResource: name, withExtension: "json")
        #endif
        guard let found else { throw FixtureError.missing(name) }
        return found
    }
}

private final class BundleMarker {}

enum FixtureError: Error { case missing(String), badStyle(String) }

extension LabelGeometry {
    /// What differs from another layout by more than 0.01 pt, or nil.
    func difference(from other: LabelGeometry) -> String? {
        func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= 0.01 }
        guard lines.map(\.start) == other.lines.map(\.start), lines.map(\.length) == other.lines.map(\.length) else {
            return "line breaks \(lines.map { [$0.start, $0.length] }) and \(other.lines.map { [$0.start, $0.length] })"
        }
        guard close(height, other.height) else { return "height \(height) and \(other.height)" }
        for (index, pair) in zip(lines, other.lines).enumerated() {
            let (a, b) = pair
            guard close(a.x, b.x), close(a.top, b.top), close(a.width, b.width), close(a.height, b.height), close(a.baseline, b.baseline) else {
                return "line \(index): \(a) and \(b)"
            }
        }
        guard equations.map(\.position) == other.equations.map(\.position) else { return "equations at different characters" }
        for (a, b) in zip(equations, other.equations) {
            guard close(a.x, b.x), close(a.top, b.top), close(a.width, b.width), close(a.height, b.height), close(a.baseline, b.baseline) else {
                return "equation at \(a.position): \(a) and \(b)"
            }
        }
        return nil
    }
}
