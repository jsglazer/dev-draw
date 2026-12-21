@testable import DevDraw
import DevDrawCore
import Foundation
import Testing

/// What the menu of an object, the layers and the status bar do with the selection.
@MainActor
struct SelectionTests {
    @Test func theSelectionMovesToANewLayerInOneStep() throws {
        let model = try DocumentModel.sample(), before = model.session.drawing
        let ids = Set(model.shapes.prefix(2).map(\.id))
        model.select(ids)
        #expect(model.canPerform(.moveToNewLayer))
        model.perform(ObjectAction.moveToNewLayer)
        #expect(model.namesNewLayer && model.session.drawing == before, "it asks for a name first")
        model.moveSelectionToNewLayer(named: " Notes ")
        #expect(model.activeLayer.name == "Notes" && model.selection == ids)
        #expect(Set(model.page.objects(onLayers: [model.activeLayer.id]).map(\.id)) == ids && model.layersOfSelection == [model.activeLayer.id])
        model.undo()
        #expect(model.session.drawing == before)
    }

    @Test func theStatusBarTellsWhatIsSelected() throws {
        let model = try DocumentModel.sample(), shapes = model.shapes
        #expect(SelectionInfo(model).type == "Nothing selected" && SelectionInfo(model).id == nil)
        model.select([shapes[0].id])
        #expect(SelectionInfo(model).id == shapes[0].id && SelectionInfo(model).layer == "Layer: \(model.activeLayer.name)")
        model.select(Set(shapes.prefix(2).map(\.id)))
        #expect(SelectionInfo(model).type.hasPrefix("2 objects: ") && SelectionInfo(model).id == nil)
        model.moveSelectionToNewLayer(named: "Top")
        model.select(Set(model.shapes.map(\.id)))
        #expect(SelectionInfo(model).layer.hasPrefix("Layers: Top, "))
    }

    @Test func theHistoryKeepsTheCommands() throws {
        let model = try DocumentModel.sample()
        for number in 1 ... 600 { model.note("Command \(number)") }
        model.note("Command 600")
        #expect(model.lastCommand == "Command 600" && model.history.entries.count == 500 && model.history.entries.first?.text == "Command 101")
        #expect(Set(model.history.entries.map(\.id)).count == 500)
    }

    @Test func theMenuMergesAndExports() throws {
        let model = try DocumentModel(session: DrawingSession(Array(DrawingText.file("one"))))
        model.select(["a", "b"])
        #expect(!model.canPerform(.merge), "a text has no outline")
        var other = DrawingShape(id: "c", kind: .rectangle, x: 250, y: 100, width: 200, height: 80)
        model.perform([.insert(.shape(other), page: model.page.id, index: 1)])
        model.select(["a", "c"])
        #expect(model.canPerform(.merge))
        other.x = 900
        model.perform([.update(.shape(other))])
        let before = model.session.drawing
        model.perform(ObjectAction.merge)
        #expect(model.session.drawing == before && model.lastCommand.contains("touch"))
        other.x = 250
        model.perform([.update(.shape(other))])
        model.perform(ObjectAction.merge)
        #expect(model.shapes.map(\.id) == ["a", "b"] && model.selection == ["a"] && model.canPerform(.unmerge) && !model.canPerform(.merge))
        model.perform(ObjectAction.unmerge)
        #expect(Set(model.shapes.map(\.id)) == ["a", "b", "c"] && model.selection == ["a", "c"] && !model.canPerform(.unmerge))
        model.perform(ObjectAction.exportSelection)
        #expect(model.showsExport && model.exportsSelection)
        model.showsExport = false
        #expect(!model.exportsSelection)
    }

    @Test func tAndAChooseTextAndArrow() throws {
        let model = try DocumentModel.sample()
        model.select([])
        #expect(model.performPlainKey("t") && model.tool == .shape(.text))
        #expect(model.performPlainKey("a") && model.tool == .arrow)
    }
}
