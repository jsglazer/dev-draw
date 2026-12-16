import XCTest

/// Taps into a label and types an equation, the way a person would on an iPad. XCTest, because Swift Testing has no UI automation.
final class EditingUITests: XCTestCase {
    @MainActor
    func testTypingAnEquationIntoALabel() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        let window = app.windows.firstMatch
        XCTAssertTrue(app.buttons["Zoom In"].waitForExistence(timeout: 10))
        try XCTSkipIf(window.frame.width < 1000, "Needs an iPad in landscape")
        keepScreenshot("1-start")

        // The "OLS estimator" box.
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.17, dy: 0.37)).tap()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        keepScreenshot("2-editing")

        app.typeText(" $z_1$")
        XCTAssertTrue((editor.value as? String)?.contains("$z_1$") == true, "The equation shows its source while the cursor touches it")
        keepScreenshot("3-equation-source")

        app.typeText(" ok")
        XCTAssertFalse((editor.value as? String)?.contains("$z_1$") == true, "The equation is typeset once the cursor has left it")
        keepScreenshot("4-equation-typeset")

        app.buttons["Zoom In"].tap()
        app.buttons["Zoom In"].tap()
        keepScreenshot("5-zoomed")

        app.buttons["Reset Labels"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
        keepScreenshot("6-reset")
    }

    @MainActor
    private func keepScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
