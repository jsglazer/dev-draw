@testable import DevDraw
import DevDrawCore
import Foundation
import Testing

/// The page's size, formats, units and shortcuts, as the app uses them.
@MainActor
struct PageTests {
    private let preferences = CanvasPreferences(defaults: nil)

    private func model(_ text: String = "one") throws -> DocumentModel {
        try DocumentModel(session: DrawingSession(Array(DrawingText.file(text))), preferences: preferences)
    }

    @Test func thePaperIsUndoneAndSaved() throws {
        let model = try model()
        model.perform([.setPaper(Paper.Format.legal.paper.turned, page: "p")])
        #expect(model.page.sheet == CGRect(x: 0, y: 0, width: 1008, height: 612))
        #expect(String(decoding: DrawingWriter.write(model.session.drawing), as: UTF8.self).contains("\"paper\": [1008, 612]"))
        model.undo()
        #expect(model.page.paper == nil)
    }

    @Test func newDrawingsHaveTheChosenPaper() throws {
        #expect(try DocumentModel.newSession(paper: nil).drawing.pages[0].paper == nil)
        #expect(try DocumentModel.newSession(paper: Paper.Format.letter.paper).drawing.pages[0].paper == Paper(width: 612, height: 792))
    }

    @Test func preferencesAreKept() throws {
        let name = "devdraw-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let first = CanvasPreferences(defaults: defaults)
        #expect(first.unit == .pixels && first.newPaper == nil)
        (first.unit, first.newPaper) = (.inches, Paper(width: 300, height: 200))
        let second = CanvasPreferences(defaults: defaults)
        #expect(second.unit == .inches && second.newPaper == Paper(width: 300, height: 200))
        #expect(second.snapSettings(unit: 1).grid == 9)
        second.newPaper = nil
        #expect(CanvasPreferences(defaults: defaults).newPaper == nil)
    }

    @Test func aFormatGoesFromOneDrawingToAnother() throws {
        let first = try model(), second = try model()
        first.select(["a"])
        first.perform(first.page.changing(["a"]) { $0.stroke.width = 7 })
        #expect(!second.canPerform(.pasteFormat))
        first.perform(.copyFormat)
        second.select(["a", "b"])
        #expect(second.canPerform(.pasteFormat))
        second.perform(.pasteFormat)
        #expect(second.shape("a")?.stroke.width == 7 && second.shape("b")?.stroke.width == 7 && second.shape("b")?.label.text == "other")
        second.undo()
        #expect(second.shape("a")?.stroke.width != 7 && second.shape("b")?.stroke.width != 7, "one step")
    }

    @Test func anotherToolEndsThePolygon() throws {
        let model = try model()
        func click(_ x: Double, _ y: Double) {
            model.press(at: CGPoint(x: x, y: y), unit: 1, reach: 6)
            model.release(at: CGPoint(x: x, y: y))
        }
        model.tool = .polygon
        click(10, 300)
        model.hover(at: CGPoint(x: 110, y: 300), unit: 1, reach: 6)
        #expect(model.corners.count == 1 && model.preview?.corners.count == 2)
        click(110, 300)
        model.tool = .line
        #expect(model.corners.isEmpty && model.preview == nil && model.page.objects.count == 3)
        // A single corner leaves nothing behind.
        model.tool = .polygon
        click(10, 300)
        model.tool = .select
        #expect(model.page.objects.count == 3 && model.corners.isEmpty)
    }

    @Test func nodesAndMergingWorkThroughTheModel() throws {
        let model = try model()
        func drag(_ from: CGPoint, _ to: CGPoint) {
            model.press(at: from, unit: 1, reach: 6)
            model.move(to: to)
            model.release(at: to)
        }
        model.select(["a"])
        model.tool = .nodes
        drag(CGPoint(x: 300, y: 180), CGPoint(x: 340, y: 220))
        #expect(model.shape("a")?.kind == .path && model.selection == ["a"] && model.tool == .nodes, "the tool stays for the next node")
        model.undo()
        #expect(model.shape("a")?.kind == .rectangle)
        #expect(!preferences.mergesShapes, "off until switched on")
        preferences.mergesShapes = true
        model.tool = .shape(.rectangle)
        drag(CGPoint(x: 300, y: 100), CGPoint(x: 360, y: 180))
        #expect(model.page.objects.count == 2 && model.shape("a")?.kind == .path && model.selection == ["a"])
    }

    // MARK: Layers

    @Test func layersWorkThroughTheModel() throws {
        let model = try model()
        let count = model.page.objects.count
        model.select(["a"])
        model.addLayer()
        let new = model.activeLayer
        #expect(model.page.allLayers.count == 2 && new.name == "Layer 2" && model.lastCommand == "New Layer" && model.selection == ["a"])
        model.perform(.moveToLayer(new.id))
        #expect(model.page.objects(onLayers: [new.id]).map(\.id) == ["a"] && !model.canPerform(.moveToLayer(new.id)))
        model.renameLayer(new.id, to: "  Notes ")
        model.renameLayer(new.id, to: " ")
        #expect(model.activeLayer.name == "Notes")
        model.toggleLayer(model.activeLayer, \.isLocked)
        #expect(model.selection.isEmpty && model.object(at: CGPoint(x: 101, y: 140), unit: 1, reach: 6) == nil && model.lastCommand == "Lock Layer")
        // Nothing can be drawn or pasted there.
        model.tool = .shape(.rectangle)
        model.press(at: CGPoint(x: 10, y: 300), unit: 1, reach: 6)
        model.release(at: CGPoint(x: 10, y: 300))
        model.paste("text")
        #expect(model.page.objects.count == count && model.lastCommand.contains("locked"))
        model.toggleLayer(model.activeLayer, \.isLocked)
        model.paste("text")
        #expect(model.page.objects(onLayers: [new.id]).count == 2)
        model.pickLayer("layer-1", extends: true)
        #expect(model.selectedLayers == ["layer-1", new.id])
        model.mergeLayers()
        #expect(model.page.allLayers.map(\.name) == ["Notes"] && model.page.objects.count == count + 1)
        model.addLayer()
        model.pickLayer(new.id)
        model.deleteLayers()
        #expect(model.page.objects.isEmpty && model.page.allLayers.count == 1)
        model.undo()
        #expect(model.page.objects.count == count + 1 && model.lastCommand.hasPrefix("Undo "))
    }

    @Test func severalLayersArePickedAndLetGo() throws {
        let model = try model()
        model.addLayer()
        model.addLayer()
        let ids = model.page.allLayers.map(\.id)
        #expect(model.selectedLayers == [ids[2]])
        model.pickLayer(ids[0], adds: true)
        #expect(model.selectedLayers == [ids[0], ids[2]] && model.activeLayer.id == ids[0])
        model.pickLayer(ids[0], adds: true)
        #expect(model.selectedLayers == [ids[2]] && model.activeLayer.id == ids[2])
        model.pickLayer(ids[2], adds: true)
        #expect(model.selectedLayers == [ids[2]], "one stays picked")
    }

    // MARK: Keys, looks and printing

    @Test func singleKeysWorkOnlyWithoutASelection() throws {
        let model = try model(), grid = preferences.usesGrid
        #expect(Set(AppCommand.plainKeys.map(\.key)).count == AppCommand.plainKeys.count && AppCommand.plainKeys.allSatisfy { $0.command.entry != nil })
        model.select(["a"])
        #expect(!model.performPlainKey("g") && preferences.usesGrid == grid)
        model.select([])
        #expect(model.performPlainKey("g") && preferences.usesGrid != grid && model.lastCommand == (grid ? "Hide Grid" : "Show Grid"))
        #expect(model.performPlainKey("n") && model.tool == .nodes && model.performPlainKey("l") && model.tool == .line)
        #expect(model.performPlainKey("s") && model.tool == .select && !model.performPlainKey("x"))
        var tools: [CanvasTool] = []
        for _ in 0 ..< 10 { #expect(model.performPlainKey("d")); tools.append(model.tool) }
        #expect(Set(tools).count == 9 && tools[0] == .shape(.rectangle) && tools[7] == .polygon && tools[8] == .freeform && tools[9] == tools[0])
        #expect(model.lastCommand == "Rectangle")
        #expect(model.performPlainKey("c") && model.showsLook && model.performPlainKey("e") && model.showsExport)
        #expect(model.performPlainKey("p") && model.showsPrint)
        #expect(!model.performPlainKey("r"), "there is no linked file to reload")
        #expect(model.performPlainKey("f") && model.inspectorTab == .data && model.showsInspector && !model.wantsDataFile, "the drawing has no folder yet")
    }

    @Test func newObjectsGetTheChosenLook() throws {
        let look = DrawingLook(fill: nil, stroke: Stroke(color: RGBA(red: 0, green: 0, blue: 1, alpha: 0.4), width: 3, dash: .dotted), textColor: .black)
        #expect(DrawingLook(stored: look.stored) == look && DrawingLook(stored: [:]) == nil)
        let model = try model()
        preferences.look = look
        model.tool = .shape(.ellipse)
        model.press(at: CGPoint(x: 10, y: 300), unit: 1, reach: 6)
        model.release(at: CGPoint(x: 10, y: 300))
        guard case let .shape(shape)? = model.page.objects.last else { Issue.record("no shape"); return }
        #expect(shape.kind == .ellipse && shape.fill == nil && shape.stroke.width == 3 && shape.stroke.dash == .dotted)
        #expect(model.lastCommand == "Draw Ellipse: \(shape.id)")
        #expect(model.shape("a")?.stroke.width == 1.5, "the others stay as they are")
    }

    @Test func theAreaFallsBackToEverything() throws {
        let model = try model()
        model.select([])
        #expect(AreaChoice.available(in: model) == [.extents] && AreaChoice.selection.area(in: model) == .extents)
        #expect(AreaChoice.page.area(in: model) == .extents && AreaChoice.screen.area(in: model) == .extents)
        model.select(["a"])
        model.visibleRect = { CGRect(x: 0, y: 0, width: 300, height: 200) }
        model.perform([.setPaper(Paper.Format.letter.paper, page: model.page.id)])
        #expect(AreaChoice.available(in: model) == AreaChoice.allCases && AreaChoice.selection.area(in: model) == .selection(["a"]))
        #expect(try model.printout(.page).starts(with: Data("%PDF".utf8)))
    }

    @Test func theLayersPanelOpensInTheSidebarOrOnItsOwn() throws {
        let model = try model()
        #expect(model.layersPlace == .sidebar, "shown as soon as the inspector is")
        model.perform(.showLayers)
        #expect(model.layersPlace == .sidebar && model.showsInspector)
        model.perform(.floatLayers)
        #expect(model.layersPlace == .floating)
        model.perform(.showLayers)
        #expect(model.layersPlace == .hidden)
    }

    @Test func theShortcutsFileIsFollowed() throws {
        let folder = try TemporaryFolder()
        let shortcuts = Shortcuts(url: folder.url.appending(path: "sub/shortcuts.json"))
        #expect(shortcuts[.object(.duplicate)] == KeyShortcut("d") && shortcuts[.tool(.polygon)] == nil && shortcuts.file.problems.isEmpty)
        #expect(shortcuts.text == shortcuts.standardText && shortcuts.read(shortcuts.text.utf8).problems.isEmpty, "the standard shortcuts are all allowed")
        try shortcuts.save(#"{"toolPolygon": "cmd+shift+p"}"#)
        #expect(shortcuts[.tool(.polygon)] == KeyShortcut("p", [.command, .shift]))
        try Data(#"{"toolPolygon": "cmd+s", "duplicate": "cmd+u"}"#.utf8).write(to: shortcuts.url)
        shortcuts.load()
        #expect(shortcuts.file.problems.count == 1 && shortcuts[.object(.duplicate)] == KeyShortcut("u") && shortcuts[.tool(.polygon)] == nil)
        try FileManager.default.removeItem(at: shortcuts.url)
        shortcuts.load()
        #expect(shortcuts[.object(.duplicate)] == KeyShortcut("d"))
    }

    @Test func everyCommandHasItsOwnName() {
        #expect(Set(AppCommand.all.map(\.id)).count == AppCommand.all.count && Set(AppCommand.all.map(\.command)).count == AppCommand.all.count)
        let standard = AppCommand.all.compactMap(\.standard)
        #expect(Set(standard).count == standard.count)
        let arranging = ObjectAction.format + ObjectAction.grouping + ObjectAction.order + ObjectAction.alignment
        #expect(arranging.allSatisfy { action in AppCommand.all.contains { $0.command == .object(action) && $0.title == action.title } })
    }

    #if os(iOS)
        @Test func fontFilesCanBeAddedAndRemoved() throws {
            let library = FontLibrary.shared, folder = try TemporaryFolder()
            // Any font file that is at hand: one of the equations' fonts.
            let files = FileManager.default.enumerator(at: Bundle.main.bundleURL, includingPropertiesForKeys: nil)
            let file = try #require(files?.compactMap { $0 as? URL }.first { $0.lastPathComponent == "KaTeX_Fraktur-Regular.ttf" })
            let family = try #require(LabelFont(rawValue: "KaTeX_Fraktur"))
            #expect(!library.added.contains(family))
            let text = folder.url.appending(path: "fake.ttf")
            try Data("no font".utf8).write(to: text)
            #expect(try library.add([file, text]) == ["fake.ttf"])
            #expect(library.added.contains(family) && library.isAvailable(family))
            try library.remove(family)
            #expect(!library.added.contains(family))
            #expect((try? FileManager.default.contentsOfDirectory(atPath: FontLibrary.folder.path))?.contains("fake.ttf") == false)
        }
    #endif
}
