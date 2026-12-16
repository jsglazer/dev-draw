import CoreGraphics
@testable import DevDrawCore
import Foundation
import Testing

struct PageEditingTests {
    private func result(_ objects: String, _ change: (Page) -> [EditCommand]) throws -> Page {
        var drawing = try Make.drawing(objects)
        for command in change(drawing.pages[0]) { _ = try drawing.apply(command) }
        return drawing.pages[0]
    }

    private let three = Make.box("a") + ", " + at(200, 100, Make.box("b").replacing("\"width\": 100", with: "\"width\": 40")) + ", " + at(
        500,
        30,
        Make.box("c"),
    )

    @Test("Lining up", arguments: [
        (Page.Alignment.left, [0.0, 0, 0], [0.0, 100, 30]), (.center, [250, 280, 250], [0, 100, 30]), (.right, [500, 560, 500], [0, 100, 30]),
        (.top, [0, 200, 500], [0, 0, 0]), (.middle, [0, 200, 500], [50, 50, 50]), (.bottom, [0, 200, 500], [100, 100, 100]),
    ])
    func aligning(_ alignment: Page.Alignment, x: [Double], y: [Double]) throws {
        let page = try result(three) { $0.aligning(["a", "b", "c"], alignment) }
        #expect(["a", "b", "c"].compactMap { page.shape($0)?.x } == x && ["a", "b", "c"].compactMap { page.shape($0)?.y } == y)
    }

    @Test func distributingMakesEqualGaps() throws {
        let page = try result(three) { $0.distributing(["a", "b", "c"], .horizontal) }
        #expect(["a", "b", "c"].compactMap { page.shape($0)?.x } == [0, 280, 500])
        #expect(try result(three) { $0.distributing(["a", "b"], .horizontal) } == Make.drawing(three).pages[0])
    }

    @Test func groupsLineUpAsOne() throws {
        let grouped = three.replacing("\"id\": \"a\"", with: "\"group\": \"g\", \"id\": \"a\"").replacing(
            "\"id\": \"b\"",
            with: "\"group\": \"g\", \"id\": \"b\"",
        )
        let page = try result(grouped) { $0.aligning(["a", "b", "c"], .right) }
        #expect(page.shape("a")?.x == 360 && page.shape("b")?.x == 560 && page.shape("c")?.x == 500)
    }

    @Test func grouping() throws {
        let page = try result(three) { $0.grouping(["a", "c"]) }
        #expect(page.objects.map(\.group) == ["group-1", nil, "group-1"] && page.expanded(["a"]) == ["a", "c"])
        #expect(try result(three) { $0.grouping(["a"]) }.objects.allSatisfy { $0.group == nil })
        var drawing = try Make.drawing(three)
        for command in drawing.pages[0].grouping(["a", "b"]) { _ = try drawing.apply(command) }
        for command in drawing.pages[0].ungrouping(["a", "b"]) { _ = try drawing.apply(command) }
        #expect(try drawing == Make.drawing(three))
    }

    @Test("Changing the order", arguments: [
        (.front, ["a"], "bcda"), (.back, ["c"], "cabd"), (.forward, ["a"], "bacd"), (.forward, ["a", "b"], "cabd"), (.backward, ["c", "d"], "acdb"),
        (.forward, ["d"], "abcd"), (.backward, ["a", "c"], "acbd"),
    ] as [(Page.Layer, Set<String>, String)])
    func layers(_ layer: Page.Layer, ids: Set<String>, expected: String) throws {
        let page = try result(["a", "b", "c", "d"].map { Make.box($0) }.joined(separator: ", ")) { $0.moving(ids, to: layer) }
        #expect(page.objects.map(\.id).joined() == expected)
    }

    @Test func copiesAreCompleteAndIndependent() throws {
        let objects = Make
            .box("a", ##""fill": "#FF0000", "group": "g", "future": 1, "text": "$x$""##) + ", " + at(300, 0, Make.box("b", "\"group\": \"g\"")) + ", "
            + Make.link("c", #"{"shape": "a", "at": [1, 0.5]}"#, #"{"shape": "b"}"#)
        var drawing = try Make.drawing(objects)
        let source = drawing.pages[0].copies(of: ["a", "c"])
        let text = Clipboard.text(for: source)
        let pasted = try #require(Clipboard.objects(in: text))
        #expect(pasted == source)
        let (commands, ids) = drawing.adding(pasted, to: drawing.pages[0], x: 10, y: 20)
        for command in commands { _ = try drawing.apply(command) }
        #expect(ids == ["rectangle-1", "connector-1"] && drawing.pages[0].objects.map(\.id) == ["a", "b", "c", "rectangle-1", "connector-1"])
        let copy = try #require(drawing.shape("rectangle-1"))
        #expect(copy.x == 10 && copy.y == 20 && copy.fill?.hex == "#FF0000" && copy.label.text == "$x$" && copy.group == "group-1" && copy.extra
            .map(\.key) == ["future"])
        guard case let .connector(link) = drawing.object("connector-1") else { Issue.record("no connector"); return }
        #expect(link.from.place == .fixed(on: "rectangle-1", at: DrawingPoint(x: 1, y: 0.5)) && link.to.place == .free(DrawingPoint(x: 310, y: 45)))
        #expect(Clipboard.objects(in: "hello") == nil)
    }

    /// A copied connector ends where it was attached to shapes that are not copied with it.
    @Test func aCopiedConnectorStaysWhereItWas() throws {
        let objects = boxes + ", " + Make.link("c", #"{"shape": "a", "at": [1, 0.5]}"#, #"{"shape": "b", "at": [0, 0.5]}"#)
        guard case let .connector(copy) = try Make.drawing(objects).pages[0].copies(of: ["c"]).first else { Issue.record("no connector"); return }
        #expect(copy.from.place == .free(DrawingPoint(x: 100, y: 25)) && copy.to.place == .free(DrawingPoint(x: 300, y: 225)))
    }

    @Test func changingLooksTouchesOnlyWhatDiffers() throws {
        let page = try Make.drawing(three).pages[0]
        #expect(page.changing(["a", "b"]) { $0.stroke.width = 3 }.count == 2)
        #expect(page.changing(["a", "b"]) { $0.stroke.width = 1.5 }.isEmpty)
    }
}
