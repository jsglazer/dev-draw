@testable import DevDrawCore
import Testing

/// Gives the same sequence for the same seed, on every run.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 { // SplitMix64
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

struct EditHistoryTests {
    private func start() throws -> Drawing { try #require(DrawingReader.read(Array(DrawingFormatTests.canonical.utf8)).drawing) }

    private func randomData(for drawing: Drawing, number: Int, using random: inout SeededGenerator) -> EditCommand {
        if Bool.random(using: &random) {
            // Now and then too large.
            let width = Double.random(in: 10 ... 15000, using: &random)
            return .setPaper(Bool.random(using: &random) ? nil : Paper(width: width, height: 100), page: drawing.pages[0].id)
        }
        // An alias that starts with a digit is refused.
        let alias = ["m", "s", "1"].randomElement(using: &random) ?? "m"
        return .setData(drawing.data.filter { $0.alias != alias } + [DataFixtures.link(alias, "\(number).csv", ["n": "\(number)"])])
    }

    /// A random command. Some are refused on purpose, such as removing a shape that a connector is attached to.
    private func randomCommand(for drawing: Drawing, number: Int, using random: inout SeededGenerator) throws -> EditCommand {
        let page = try #require(drawing.pages.randomElement(using: &random))
        let shapes = page.objects.compactMap { if case let .shape(shape) = $0 { shape } else { nil } }
        switch Int.random(in: 0 ..< 12, using: &random) {
        case 0, 1:
            let kind = try #require(ShapeKind.allCases.randomElement(using: &random))
            var shape = DrawingShape(id: "new\(number)", kind: kind, x: .random(in: -500 ... 500, using: &random), y: 1.005, width: 10, height: 20)
            if kind == .path { shape.points = [DrawingPoint(x: 0, y: 0), DrawingPoint(x: 0.33333, y: 1)] }
            return .insert(.shape(shape), page: page.id, index: .random(in: 0 ... 9, using: &random))
        case 2:
            let ends = [shapes.randomElement(using: &random), shapes.randomElement(using: &random)].map {
                ConnectorEnd($0.map { .nearestSide(of: $0.id) } ?? .free(DrawingPoint(x: 1, y: 2)))
            }
            return .insert(.connector(Connector(id: "new\(number)", from: ends[0], to: ends[1])), page: page.id, index: .random(in: 0 ... 9, using: &random))
        case 3, 4:
            return .remove(id: page.objects.randomElement(using: &random)?.id ?? "none")
        case 5:
            return try Bool.random(using: &random) ? .load(Make.drawing(Make.box("loaded\(number)"))) : randomData(for: drawing, number: number, using: &random)
        case 6:
            // Now and then one is missing, which must be refused.
            return .reorder(
                page: page.id,
                ids: Array(page.objects.map(\.id).shuffled(using: &random).dropFirst(Int.random(in: 0 ... 8, using: &random) == 0 ? 1 : 0)),
            )
        case 7:
            // Whole operations of the canvas, which must never be refused.
            let some = Set(page.objects.map(\.id).filter { _ in Bool.random(using: &random) })
            return page.moving(some, x: 5, y: -3).first ?? .remove(id: "none")
        default:
            guard var shape = shapes.randomElement(using: &random) else { return .remove(id: "none") }
            shape.x = .random(in: -1000 ... 1000, using: &random)
            shape.rotation = .random(in: -400 ... 400, using: &random) // sometimes out of range
            shape.label.text += ["a", "$x$", "\n", "\t", "é"].randomElement(using: &random) ?? ""
            return .update(.shape(shape))
        }
    }

    @Test(arguments: UInt64(1) ... 40)
    func undoingAndRedoingEverythingIsExact(seed: UInt64) throws {
        var random = SeededGenerator(state: seed)
        let start = try start()
        var history = EditHistory(start)
        var states = [start]
        var refused = 0
        for number in 0 ..< 120 {
            let before = history.drawing
            let commands = try (0 ..< Int.random(in: 1 ... 3, using: &random)).map {
                try randomCommand(for: history.drawing, number: number * 10 + $0, using: &random)
            }
            do {
                try history.perform(commands)
                if history.drawing != before { states.append(history.drawing) }
            } catch {
                refused += 1
                #expect(history.drawing == before, "a refused command must change nothing")
            }
            // Whatever happened, the drawing can be saved and read back as it is.
            let result = DrawingReader.read(DrawingWriter.write(history.drawing))
            #expect(result.drawing == history.drawing)
        }
        #expect(refused > 0 && states.count > 20)
        let final = history.drawing
        for state in states.dropLast().reversed() {
            history.undo()
            #expect(history.drawing == state)
        }
        #expect(history.drawing == start && !history.canUndo && history.revision == 0)
        while history.canRedo { history.redo() }
        #expect(history.drawing == final)
    }

    private func typing(_ text: String, in drawing: Drawing) throws -> [EditCommand] {
        var shape = try #require(drawing.shape("b"))
        shape.label.text = text
        return [.update(.shape(shape))]
    }

    @Test func typingIsOneStepUntilTheLabelIsLeft() throws {
        let start = try start()
        var history = EditHistory(start)
        for text in ["x", "xy", "xyz"] { try history.perform(typing(text, in: history.drawing), mergeKey: "1") }
        try history.perform(typing("later", in: history.drawing), mergeKey: "2")
        history.undo()
        #expect(history.drawing.shape("b")?.label.text == "xyz")
        history.undo()
        #expect(history.drawing == start && !history.canUndo)
        history.redo()
        #expect(history.drawing.shape("b")?.label.text == "xyz")
        try history.perform(typing("new", in: history.drawing), mergeKey: "1")
        #expect(!history.canRedo)
        history.undo()
        #expect(history.drawing.shape("b")?.label.text == "xyz", "typing after an undo is a step of its own")
    }

    @Test func changingSeveralObjectsBySliderIsOneStep() throws {
        let start = try start()
        var history = EditHistory(start)
        for width in [2.0, 3, 4] { try history.perform(history.drawing.pages[0].changing(["a", "b"]) { $0.stroke.width = width }, mergeKey: "width") }
        try history.perform(history.drawing.pages[0].changing(["a"]) { $0.stroke.width = 9 }, mergeKey: "width")
        history.undo()
        #expect(history.drawing.shape("a")?.stroke.width == 4 && history.drawing.shape("b")?.stroke.width == 4)
        history.undo()
        #expect(history.drawing == start && !history.canUndo)
    }

    @Test func typingThatIsTakenBackLeavesNoStep() throws {
        var history = try EditHistory(start())
        try history.perform(typing("x", in: history.drawing), mergeKey: "1")
        try history.perform(typing("one line", in: history.drawing), mergeKey: "1")
        #expect(!history.canUndo && history.revision == 0)
    }

    @Test func commandsThatWouldBreakTheDrawingAreRefused() throws {
        let start = try start()
        var history = EditHistory(start)
        let shape = try #require(start.shape("a"))
        var huge = shape
        huge.x = .nan
        var long = shape
        long.label.text = String(repeating: "a", count: LabelLimits.maxLabelLength + 1)
        let free = ConnectorEnd(.free(DrawingPoint(x: 0, y: 0)))
        let cases: [(EditCommand, EditError)] = [
            (.remove(id: "a"), .shapeInUse("a", connector: "c")),
            (.remove(id: "zz"), .unknownObject("zz")),
            (.insert(.shape(shape), page: "two", index: 0), .duplicateID("a")),
            (.insert(.shape(DrawingShape(id: "one", kind: .text, x: 0, y: 0, width: 1, height: 1)), page: "two", index: 0), .duplicateID("one")),
            (.insert(.shape(DrawingShape(id: "n", kind: .text, x: 0, y: 0, width: 1, height: 1)), page: "zz", index: 0), .unknownPage("zz")),
            (
                .insert(.connector(Connector(id: "n", from: ConnectorEnd(.nearestSide(of: "a")), to: free)), page: "two", index: 0),
                .missingShape("a", connector: "n")
            ),
            (.update(.connector(Connector(id: "a", from: free, to: free))), .unknownObject("a")),
            (.update(.shape(huge)), .valueOutOfRange("a")),
            (.reorder(page: "one", ids: ["a", "b"]), .incompleteOrder(page: "one")),
            (.reorder(page: "one", ids: ["a", "a", "b", "c", "e"]), .incompleteOrder(page: "one")),
            (.insert(.shape(DrawingShape(id: "n", kind: .path, x: 0, y: 0, width: 1, height: 1)), page: "two", index: 0), .valueOutOfRange("n")),
            (.update(.shape(long)), .label(.tooLong(length: LabelLimits.maxLabelLength + 1, limit: LabelLimits.maxLabelLength))),
        ]
        for (command, error) in cases {
            #expect(throws: error) { try history.perform([command]) }
        }
        #expect(history.drawing == start && !history.canUndo)
    }

    @Test func textIsCleanedOnTheWayIn() throws {
        var history = try EditHistory(start())
        try history.perform(typing("a\tb\r\nc\u{7}", in: history.drawing))
        #expect(history.drawing.shape("b")?.label.text == "a    b\nc")
    }
}

struct ConnectorPathTests {
    private func path(_ from: String, _ to: String, shapes: String) throws -> [DrawingPoint] {
        let page = try Make.drawing(shapes + ", " + Make.link("c", from, to)).pages[0]
        guard case let .connector(connector) = page.objects.last else { return [] }
        return try RouteTests.points(#require(page.route(of: connector)))
    }

    @Test func endsGoToTheNearestSide() throws {
        let boxes = Make.box("a") + ", " + Make.box("b").replacing("\"x\": 0", with: "\"x\": 300")
        #expect(try path(#"{"shape": "a"}"#, #"{"shape": "b"}"#, shapes: boxes) == [DrawingPoint(x: 100, y: 25), DrawingPoint(x: 300, y: 25)])
        #expect(try path(#"{"shape": "a"}"#, #"{"point": [50, 500]}"#, shapes: boxes) == [DrawingPoint(x: 50, y: 50), DrawingPoint(x: 50, y: 500)])
    }

    @Test func fixedPlacesTurnWithTheShape() throws {
        let box = Make.box("a", "\"rotation\": 90")
        #expect(try path(#"{"shape": "a", "at": [1, 0.5]}"#, #"{"point": [0, 0]}"#, shapes: box) == [DrawingPoint(x: 50, y: 75), DrawingPoint(x: 0, y: 0)])
    }

    @Test func theSheetGrowsToHoldEverything() throws {
        #expect(try Make.drawing(Make.box("a")).pages[0].home == RotatedRect(x: 0, y: 0, width: 1180, height: 820, degrees: 0))
        let home = try Make.drawing(Make.box("a").replacing("\"x\": 0", with: "\"x\": -200")).pages[0].home
        #expect(home == RotatedRect(x: -240, y: -40, width: 1420, height: 860, degrees: 0))
    }
}
