import XCTest

/// Creates a drawing in the file browser, types an equation and closes it, the way a person would on an iPad. XCTest, because Swift Testing has no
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

        // The "OLS estimator" box.
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.17, dy: 0.37)).tap()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        keepScreenshot("2-editing")

        app.typeText(" $z_1$")
        XCTAssertTrue((editor.value as? String)?.contains("$z_1$") == true, "The equation shows its source while the cursor touches it")
        app.typeText(" ok")
        XCTAssertFalse((editor.value as? String)?.contains("$z_1$") == true, "The equation is typeset once the cursor has left it")
        keepScreenshot("3-equation-typeset")

        app.buttons["Zoom In"].tap()
        keepScreenshot("4-zoomed")

        app.buttons["Undo"].firstMatch.tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Undo"].firstMatch.isEnabled)
        app.buttons["Redo"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Undo"].firstMatch.isEnabled)
        keepScreenshot("5-redone")

        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 10))
        keepScreenshot("6-closed")
    }

    @MainActor
    private func keepScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
