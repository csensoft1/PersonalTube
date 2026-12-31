import XCTest
import XCUIAutomation

@MainActor
final class PersonalTubeUITests: XCTestCase {
    private func launch() -> XCUIApplication {
        let app = XCUIApplication(bundleIdentifier: "csensoft.Personal-Tube")
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        return app
    }

    func testPrivacyBeforeLogin() {
        let app = launch()
        let policy = app.buttons["privacyPolicy"]
        XCTAssertTrue(policy.waitForExistence(timeout: 15))
        policy.tap()
        XCTAssertTrue(app.navigationBars["Privacy policy"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Erase all accounts on this device"].exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(policy.waitForExistence(timeout: 5))
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testPreviewNavigation() {
        let app = launch()
        let preview = app.buttons["sampleFeed"]
        XCTAssertTrue(preview.waitForExistence(timeout: 15))
        preview.tap()
        let explore = app.buttons["tab-1"]
        guard explore.waitForExistence(timeout: 20) else {
            XCTFail("The sample feed did not open")
            return
        }
        capture("Home")
        explore.tap()
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5))
        capture("Explore")
        app.buttons["tab-2"].tap()
        XCTAssertTrue(app.segmentedControls.firstMatch.waitForExistence(timeout: 5))
        capture("Library")
        app.buttons["tab-3"].tap()
        XCTAssertTrue(app.navigationBars["Sample profiles"].waitForExistence(timeout: 5))
        capture("Profiles")
        app.buttons["Done"].tap()
        app.buttons["tab-0"].tap()
        app.buttons["demoDashboard"].tap()
        XCTAssertTrue(app.navigationBars["Parent dashboard"].waitForExistence(timeout: 5))
        capture("Parent dashboard")
        app.buttons["Done"].tap()
        app.buttons["exitPreview"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
    }
}
