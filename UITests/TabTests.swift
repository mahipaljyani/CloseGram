import XCTest

/// Taps through the bar. Runs signed out, so -showTabs keeps the bar up on the login page.
final class TabTests: XCTestCase {
    func testSwitchingTabs() {
        let app = XCUIApplication()
        app.launchArguments = ["-messagesOnly", "NO", "-quietHours", "NO", "-pauseOnOpen", "NO", "-dailyLimit", "0", "-showTabs"]
        app.launch()

        let home = app.buttons["tab-home"]
        XCTAssertTrue(home.waitForExistence(timeout: 30))
        XCTAssertTrue(home.isSelected, "The app should open on Home")

        // Twice around: the first visit makes each page, the second one reuses it.
        for _ in 0..<2 {
            for name in ["tab-search", "tab-messages", "tab-profile", "tab-home"] {
                let tab = app.buttons[name]
                tab.tap()
                let lit = expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: tab)
                wait(for: [lit], timeout: 2)
                XCTAssertEqual(app.state, .runningForeground, "App stopped after opening \(name)")
            }
        }
        XCTAssertFalse(app.buttons["tab-search"].isSelected, "Only one tab should be selected")

        // Switching and swiping together is where a redraw mid-touch would crash.
        app.webViews.firstMatch.swipeUp()
        app.buttons["tab-messages"].tap()
        app.webViews.firstMatch.swipeDown()
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testSettingsOpenFromTheRightEdge() {
        let app = XCUIApplication()
        app.launchArguments = ["-pauseOnOpen", "NO", "-dailyLimit", "0", "-showTabs"]
        app.launch()
        let settings = app.buttons["settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 30))
        settings.tap()
        XCTAssertTrue(app.navigationBars["CloseGram"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["tab-home"].waitForExistence(timeout: 5))
    }
}
