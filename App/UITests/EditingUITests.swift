import XCTest

/// Creates a drawing in the file browser, draws, types an equation, opens the export and closes the drawing, the way a person would on an iPad. XCTest, because
/// Swift Testing has no
/// UI automation.
final class EditingUITests: XCTestCase {
    @MainActor
    func testCreatingAndEditingADrawing() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20))
        try XCTSkipIf(app.windows.firstMatch.frame.width < 1000, "Needs an iPad in landscape")
        let done = app.buttons["Done"].firstMatch
        keepScreenshot("0-browser")
        let create = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] 'Create Document' OR label CONTAINS[c] 'New Document' OR identifier CONTAINS[c] 'create'"))
            .firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 20))
        create.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 20))
        keepScreenshot("1-start")

        let window = app.windows.firstMatch
        func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
        func draw(_ tool: String, from start: XCUICoordinate, to end: XCUICoordinate) {
            app.buttons[tool].firstMatch.tap()
            start.press(forDuration: 0.1, thenDragTo: end)
        }
        // A new drawing is empty. Draw two shapes and an arrow between them.
        draw("Rectangle", from: at(0.1, 0.3), to: at(0.3, 0.5))
        draw("Ellipse", from: at(0.45, 0.55), to: at(0.6, 0.75))
        draw("Arrow", from: at(0.2, 0.4), to: at(0.52, 0.65))
        keepScreenshot("2-drawn")

        // The first tap selects and the second opens the label.
        at(0.14, 0.35).tap()
        let editor = app.textViews.firstMatch
        XCTAssertFalse(editor.exists)
        at(0.14, 0.35).tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        app.typeText("Slope $z_1$")
        XCTAssertTrue((editor.value as? String)?.contains("$z_1$") == true, "The equation shows its source while the cursor touches it")
        app.typeText(" ok")
        XCTAssertFalse((editor.value as? String)?.contains("$z_1$") == true, "The equation is typeset once the cursor has left it")
        keepScreenshot("3-equation-typeset")

        app.buttons["Data"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Link File…"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Link File…"].firstMatch.isEnabled)
        keepScreenshot("3b-data")
        app.buttons["Link File…"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["FullDocumentManagerViewControllerNavigationBar"].waitForExistence(timeout: 15), "The file picker")
        keepScreenshot("3c-picker")
        app.buttons["Cancel"].firstMatch.tap()
        // A tap goes nowhere while the picker is still closing.
        let undo = app.buttons["Undo"].firstMatch
        wait(for: [expectation(for: NSPredicate(format: "hittable == true"), evaluatedWith: undo)], timeout: 10)

        undo.tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
        app.buttons["Redo"].firstMatch.tap()
        XCTAssertFalse(app.buttons["Redo"].firstMatch.isEnabled)

        // Dragging the selected shape takes the arrow along.
        at(0.14, 0.35).press(forDuration: 0.1, thenDragTo: at(0.2, 0.6))
        keepScreenshot("4-moved")

        app.buttons["Style"].firstMatch.tap()
        let name = app.textFields["object-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        app.typeText("Router 1\n")
        XCTAssertEqual(app.staticTexts["object-type"].firstMatch.label, "Router 1 (Rectangle): Rename")
        XCTAssertTrue(app.staticTexts["Perimeter"].firstMatch.exists && app.staticTexts["Area"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["object-perimeter"].firstMatch.exists && app.staticTexts["object-area"].firstMatch.exists)
        XCTAssertTrue(app.buttons["Import Pictures…"].firstMatch.exists)
        keepScreenshot("4a-name")

        app.buttons["Polygon"].firstMatch.tap()
        for (x, y) in [(0.3, 0.55), (0.4, 0.6), (0.33, 0.8)] { at(x, y).tap() }
        keepScreenshot("4b-corners")
        at(0.3, 0.55).tap()
        XCTAssertTrue(app.buttons["Select"].firstMatch.isSelected, "The polygon is closed")
        keepScreenshot("4c-polygon")

        // A long press opens the menu of an object.
        at(0.2, 0.6).press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Move to Layer"].firstMatch.waitForExistence(timeout: 5))
        keepScreenshot("4c-menu")
        at(0.6, 0.2).tap()
        XCTAssertTrue(app.buttons["Move to Layer"].firstMatch.waitForNonExistence(timeout: 5))

        // A wide window shows them from the start.
        if !app.buttons["New Layer"].firstMatch.exists { app.buttons["Layers"].firstMatch.tap() }
        XCTAssertTrue(app.buttons["New Layer"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["New Layer"].firstMatch.tap()
        XCTAssertEqual(app.staticTexts["last-command"].firstMatch.label, "New Layer")
        keepScreenshot("4c-layers")
        let lower = app.buttons["Layer 1"].firstMatch, upper = app.buttons["Layer 2"].firstMatch
        XCTAssertLessThan(upper.frame.minY, lower.frame.minY)
        // To the upper edge of the other row.
        let start = lower.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = upper.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
        start.press(forDuration: 0.6, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.5)
        wait(for: [expectation(for: NSPredicate { _, _ in lower.frame.minY < upper.frame.minY }, evaluatedWith: nil)], timeout: 5)
        XCTAssertEqual(app.staticTexts["last-command"].firstMatch.label, "Reorder Layer")
        app.buttons["Layers in a Separate Window"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Put Layers in the Sidebar"].firstMatch.waitForExistence(timeout: 5))
        keepScreenshot("4c-layers-floating")
        app.buttons["Close Layers"].firstMatch.tap()

        app.buttons["Library"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Choose Folder…"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["object-type"].firstMatch.exists && app.staticTexts["object-layer"].firstMatch.exists)
        keepScreenshot("4c-library")

        app.buttons["Print"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Print"].waitForExistence(timeout: 5))
        app.navigationBars["Print"].buttons["Print…"].tap()
        let close = app.buttons["Close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 15), "The print dialog of the system")
        keepScreenshot("4c-print")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))

        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        app.collectionViews.firstMatch.swipeUp()
        XCTAssertTrue(app.buttons["Edit Shortcuts File…"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Add Font Files…"].firstMatch.exists)
        keepScreenshot("4d-settings")
        app.buttons["Edit Shortcuts File…"].firstMatch.tap()
        XCTAssertTrue(app.textViews["shortcuts-file"].firstMatch.waitForExistence(timeout: 5))
        keepScreenshot("4e-shortcuts")
        app.buttons["Cancel"].firstMatch.tap()
        app.navigationBars["Settings"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForNonExistence(timeout: 5))

        app.buttons["Export"].firstMatch.tap()
        XCTAssertTrue(app.switches["Transparent background"].firstMatch.waitForExistence(timeout: 5))
        keepScreenshot("5-export")
        app.navigationBars["Export"].buttons["Export"].tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].firstMatch.waitForExistence(timeout: 10), "The share sheet")
        keepScreenshot("6-share")
        // Outside the share sheet, and then out of the export.
        at(0.05, 0.9).tap()
        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.tap()

        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 10))
        keepScreenshot("7-closed")
    }

    @MainActor
    private func keepScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
