import CoreGraphics
@testable import DevDrawCore
import Foundation
import Testing

/// Layers in files, their order, what they protect, and the looks of new objects.
struct LayerTests {
    private static let layers = #""layers": [{"id": "low", "name": "Low"}, {"id": "mid", "name": "Mid"}, {"id": "top", "name": "Top"}], "#

    /// `c` is last in the file but on the lowest layer; `a` is first but on the highest.
    private func drawing(_ layers: String = layers) throws -> Drawing {
        let objects = [Make.box("a", #""layer": "top""#), Make.box("b", #""layer": "mid""#), Make.box("c")].joined(separator: ", ")
        return try #require(DrawingReader.read(Make.file(objects, pageExtra: layers)).drawing)
    }

    /// Carries out commands that must fit, and checks that they can be undone.
    private func after(_ commands: [EditCommand], _ drawing: Drawing) throws -> Page {
        var history = EditHistory(drawing)
        try history.perform(commands)
        let new = history.drawing
        history.undo()
        #expect(history.drawing == drawing)
        #expect(DrawingReader.read(DrawingWriter.write(new)).drawing == new && DrawingReader.read(DrawingWriter.write(new)).issues.isEmpty)
        return new.pages[0]
    }

    private func ids(_ objects: [DrawingObject]) -> [String] { objects.map(\.id) }

    @Test func layersDecideTheOrderBeforeTheListDoes() throws {
        let page = try drawing().pages[0]
        #expect(ids(page.stacked) == ["c", "b", "a"])
        #expect(page.object(at: DrawingPoint(x: 50, y: 25), tolerance: 1)?.id == "a")
        let plain = try Make.drawing(Make.box("a") + ", " + Make.box("b")).pages[0]
        #expect(ids(plain.stacked) == ["a", "b"] && plain.allLayers.count == 1 && plain.layers.isEmpty)
    }

    @Test func hiddenAndLockedLayersAreOutOfReach() throws {
        var page = try drawing().pages[0]
        page = try after(page.changingLayers(["top"]) { $0.isHidden = true }, drawing())
        #expect(ids(page.visible) == ["c", "b"] && ids(page.printed) == ["c", "b", "a"], "printing does not depend on hiding")
        var locked = Drawing(pages: [page])
        for command in page.changingLayers(["mid"], { $0.isLocked = true }) { _ = try locked.apply(command) }
        page = locked.pages[0]
        #expect(ids(page.visible) == ["c", "b"] && ids(page.editable) == ["c"])
        #expect(page.object(at: DrawingPoint(x: 50, y: 25), tolerance: 1)?.id == "c")
        for command in page.changingLayers(["low"], { $0.isPrinted = false }) { _ = try locked.apply(command) }
        #expect(ids(locked.pages[0].printed) == ["b", "a"])
    }

    @Test func aGroupIsSelectedOnlyAsFarAsItCanBe() throws {
        let objects = Make.box("a", #""group": "g", "layer": "two""#) + ", " + Make.box("b", #""group": "g""#)
        let layers = #""layers": [{"id": "one", "name": "1"}, {"id": "two", "name": "2", "locked": true}], "#
        let page = try #require(DrawingReader.read(Make.file(objects, pageExtra: layers)).drawing).pages[0]
        #expect(page.expanded(["b"]) == ["b"])
    }

    @Test func addingAndMovingLayersKeepsObjectsWhereTheyAre() throws {
        let plain = try Make.drawing(Make.box("a") + ", " + Make.box("b"))
        let (commands, id) = plain.pages[0].addingLayer(above: nil)
        let page = try after(commands, plain)
        #expect(page.layers.map(\.name) == ["Layer 1", "Layer 2"] && page.layers[1].id == id && page.objects(onLayers: [id]).isEmpty)
        // The new layer becomes the lowest. Objects without a layer of their own must not fall onto it.
        let swapped = try after(page.movingLayer(id, forward: false), Drawing(pages: [page]))
        #expect(swapped.layers[0].id == id && swapped.objects(onLayers: ["layer-1"]).count == 2)
        #expect(page.movingLayer(id, forward: true).isEmpty)
    }

    @Test func removingALayerTakesItsObjectsAndTheirLines() throws {
        let objects = [Make.box("a", #""layer": "top""#), Make.box("c"), Make.link("k", #"{"shape": "a"}"#, #"{"shape": "c"}"#)].joined(separator: ", ")
        let drawing = try #require(DrawingReader.read(Make.file(objects, pageExtra: Self.layers)).drawing), page = drawing.pages[0]
        #expect(try ids(after(page.removingLayers(["top"]), drawing).objects) == ["c"])
        // Removing the lowest, which `c` is on only by default.
        #expect(try ids(after(page.removingLayers(["low"]), drawing).objects) == ["a"])
        #expect(page.removingLayers(["low", "mid", "top"]).isEmpty, "one has to stay")
        #expect(page.canRemoveLayers(["low", "mid"]))
    }

    @Test func mergingKeepsTheOrderAndShowsWhatWasShown() throws {
        let start = try drawing(Self.layers.replacing(#""name": "Top"}"#, with: #""name": "Top", "hidden": true, "print": false}"#))
        let page = try after(start.pages[0].mergingLayers(["low", "top"]), start)
        #expect(page.layers.map(\.id) == ["mid", "top"] && ids(page.stacked) == ["b", "c", "a"])
        #expect(!page.layers[1].isHidden && page.layers[1].isPrinted)
        let locked = try drawing(Self.layers.replacing(#""name": "Top"}"#, with: #""name": "Top", "locked": true}"#)).pages[0]
        #expect(!locked.canMergeLayers(["low", "top"]) && !locked.canRemoveLayers(["top"]) && locked.moving(["c"], toLayer: "top").isEmpty)
    }

    @Test func objectsMoveToTheFrontOfAnotherLayer() throws {
        let start = try drawing(), page = start.pages[0]
        #expect(try ids(after(page.moving(["c"], toLayer: "top"), start).stacked) == ["b", "a", "c"])
        #expect(try ids(after(page.moving(["a"], toLayer: "low"), start).stacked) == ["c", "a", "b"])
        #expect(page.moving(["a"], toLayer: "top").isEmpty && page.moving(["a"], toLayer: "none").isEmpty)
    }

    @Test func bringingToTheFrontStaysWithinTheLayer() throws {
        let objects = [Make.box("a"), Make.box("t", #""layer": "top""#), Make.box("b")].joined(separator: ", ")
        let drawing = try #require(DrawingReader.read(Make.file(objects, pageExtra: Self.layers)).drawing), page = drawing.pages[0]
        #expect(ids(page.stacked) == ["a", "b", "t"])
        #expect(try ids(after(page.moving(["a"], to: .front), drawing).stacked) == ["b", "a", "t"])
        #expect(try ids(after(page.moving(["a"], to: .forward), drawing).stacked) == ["b", "a", "t"])
        #expect(try ids(after(page.moving(["b"], to: .backward), drawing).stacked) == ["b", "a", "t"])
        #expect(page.moving(["b"], to: .front).isEmpty && page.moving(["b"], to: .forward).isEmpty && page.moving(["t"], to: .back).isEmpty)
    }

    @Test func unusableLayersAreReportedAndKept() throws {
        let twice = #""layers": [{"id": "x", "name": "1"}, {"id": "x", "name": "2"}], "#
        let result = DrawingReader.read(Make.file(Make.box("a"), pageExtra: twice)), read = try #require(result.drawing)
        #expect(result.issues.count == 1 && result.issues[0].severity == .error && read.pages[0].layers.isEmpty)
        #expect(String(decoding: DrawingWriter.write(read), as: UTF8.self).contains(twice.dropLast(2)))
        let lost = DrawingReader.read(Make.file(Make.box("a", #""layer": "gone""#)))
        #expect(lost.issues.map(\.objectID) == ["a"] && lost.issues[0].severity == .error && lost.drawing != nil)
        var drawing = Drawing.blank
        #expect(throws: EditError.invalidLayers(page: "page-1")) {
            _ = try drawing.apply(.setLayers([DrawingLayer(id: "x", name: "1"), DrawingLayer(id: "x", name: "2")], page: "page-1"))
        }
    }

    @Test func copiesGoWhereTheyAreSent() throws {
        let start = try drawing(), page = start.pages[0]
        let pasted = start.adding(page.copies(of: ["a"]), to: page, layer: "mid", x: 0, y: 0)
        #expect(try ids(after(pasted.commands, start).objects(onLayers: ["mid"])).count == 2)
        let duplicated = start.adding(page.copies(of: ["a"]), to: page, x: 0, y: 0)
        #expect(try ids(after(duplicated.commands, start).objects(onLayers: ["top"])).count == 2)
        #expect(!Clipboard.text(for: page.copies(of: ["a"])).contains("layer"))
    }

    // MARK: Drawing

    private func draw(_ tool: CanvasTool, in drawing: Drawing, _ change: (inout CanvasState) -> Void) -> (blocked: Bool, step: CanvasDrag.Step) {
        var state = CanvasState(drawing: drawing, pageID: "p", selection: [], tool: tool, snap: .off, unit: 1, reach: 6)
        change(&state)
        var drag = CanvasDrag(state, at: DrawingPoint(x: 300, y: 300))
        _ = drag.move(to: DrawingPoint(x: 400, y: 380))
        return (drag.isBlocked, drag.end(at: DrawingPoint(x: 400, y: 380)))
    }

    @Test func newObjectsGoToTheirLayerWithTheirLook() throws {
        let red = RGBA(red: 1, green: 0, blue: 0, alpha: 0.5)
        let look = DrawingLook(fill: red, stroke: Stroke(color: nil, width: 4, dash: .dashed), textColor: red)
        for tool in [CanvasTool.shape(.rectangle), .shape(.text), .line, .freeform] {
            let (_, step) = try draw(tool, in: drawing()) { ($0.layer, $0.look) = ("mid", look) }
            guard case let .insert(object, _, _)? = step.commands.first else { Issue.record("\(tool) drew nothing"); continue }
            #expect(object.layer == "mid" && object.label.style.color == red)
            if case let .shape(shape) = object, shape.kind == .rectangle { #expect(shape.fill == red && shape.stroke == look.stroke) }
            if case let .shape(shape) = object, shape.kind == .text { #expect(shape.fill == nil && shape.stroke.color == nil) }
            // A line without a colour could not be seen.
            if tool == .line || tool == .freeform { #expect(object.stroke.color != nil && object.stroke.width == 4) }
        }
        let (_, plain) = try draw(.shape(.ellipse), in: Make.drawing(Make.box("a"))) { _ in }
        #expect(plain.commands == [.insert(
            .shape(DrawingShape(id: "ellipse-1", kind: .ellipse, x: 300, y: 300, width: 100, height: 80)), page: "p", index: .max,
        )])
    }

    @Test func nothingIsDrawnOnALockedLayer() throws {
        let locked = try drawing(Self.layers.replacing(#""name": "Mid"}"#, with: #""name": "Mid", "locked": true}"#))
        for tool in [CanvasTool.shape(.rectangle), .arrow, .polygon, .freeform] {
            let (blocked, step) = draw(tool, in: locked) { $0.layer = "mid" }
            #expect(blocked && step.commands.isEmpty && step.corners.isEmpty)
        }
        #expect(!draw(.select, in: locked) { $0.layer = "mid" }.blocked)
        #expect(!draw(.arrow, in: locked) { $0.layer = "top" }.blocked)
    }
}
