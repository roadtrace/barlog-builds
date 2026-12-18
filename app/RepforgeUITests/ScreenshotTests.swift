import XCTest

/// Opens every main screen with made-up demo data and saves a screenshot of each.
/// Screenshots go to $SCREENSHOT_DIR (set by CI) and into the test result.
final class ScreenshotTests: XCTestCase {
    nonisolated(unsafe) var app: XCUIApplication!
    nonisolated(unsafe) var step = 0

    nonisolated(unsafe) var prefix = ""

    @MainActor func shot(_ name: String) {
        let name = prefix + name
        sleep(1)
        step += 1
        let image = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"], !dir.isEmpty {
            let url = URL(fileURLWithPath: dir).appendingPathComponent(String(format: "%02d-%@.png", step, name))
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? image.pngRepresentation.write(to: url)
        }
    }

    @MainActor @discardableResult
    func tap(_ element: XCUIElement, wait: Double = 4) -> Bool {
        guard element.waitForExistence(timeout: wait), element.isHittable else { return false }
        element.tap()
        return true
    }

    @MainActor func back() {
        let button = app.navigationBars.buttons["BackButton"]
        if button.exists, button.isHittable { button.tap(); sleep(1); return }
        // Edge swipe, like a person going back.
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)))
        sleep(1)
    }

    @MainActor func dismissSheet() {
        for label in ["Done", "Cancel", "Close"] where app.buttons[label].exists {
            app.buttons[label].firstMatch.tap(); return
        }
        app.swipeDown(velocity: .fast)
    }

    @MainActor func testScreens() { runScreens(light: false) }

    /// The same walk in light mode (files named "light-..."), to check the light colors.
    @MainActor func testScreensLight() { runScreens(light: true) }

    @MainActor
    func runScreens(light: Bool) {
        continueAfterFailure = true
        prefix = light ? "light-" : ""
        app = XCUIApplication()
        app.launchArguments = light ? ["-RepforgeDemo", "-RepforgeLight"] : ["-RepforgeDemo"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 20))
        shot("sets-my-workouts")

        if tap(app.buttons["Streaks"]) { shot("streak-sheet"); dismissSheet() }
        if tap(app.buttons["Settings"]) {
            shot("settings")
            if tap(app.buttons["Account"]) { shot("settings-account"); back() }
            if tap(app.buttons["Display"]) { shot("settings-display"); back() }
            dismissSheet()
        }

        if tap(app.staticTexts["Push"]) {
            shot("workout-push")
            if tap(app.buttons["Exercise list options"]) { shot("workout-options-menu"); app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)).tap(); sleep(1) }
            if tap(app.staticTexts["Bench Press"]) {
                shot("history-sets")
                if tap(app.buttons["Log a set"]) { shot("set-entry-sheet"); for _ in 0..<2 { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap(); sleep(1) } }
                if tap(app.buttons["Analyze"]) { shot("history-analyze") }
                if tap(app.buttons["Records"]) { shot("history-records") }
                back()
            }
            back()
        }
        if tap(app.staticTexts["My Exercises"]) { shot("my-exercises"); back() }

        if tap(app.tabBars.buttons["Sessions"]) {
            shot("sessions")
            if tap(app.staticTexts["Yesterday"]) { shot("session-editor"); back() }
        }
        if tap(app.tabBars.buttons["Body"]) {
            shot("body")
            app.swipeUp()
            shot("body-muscle-list")
            if tap(app.staticTexts["Chest"]) { shot("muscle-chest"); back() }
            app.swipeDown()
            if tap(app.staticTexts["Weight"]) { shot("body-weight"); back() }
        }
        if tap(app.tabBars.buttons["Today"]) {
            shot("today")
            if tap(app.buttons["Choose workout date"]) { shot("today-calendar"); dismissSheet() }
        }
        if tap(app.tabBars.buttons["Sets"]) {
            let newSession = app.buttons["New Session"]
            if tap(newSession) { shot("new-session-menu") }
        }
    }
}
