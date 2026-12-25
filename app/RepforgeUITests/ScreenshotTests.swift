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

    // MARK: Newer screens (rest dial, advice card, About, multisets, next target)

    /// Taps the first visible button whose label contains `text`.
    @MainActor @discardableResult
    func tapButton(containing text: String) -> Bool {
        let matches = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text))
        guard matches.firstMatch.waitForExistence(timeout: 4) else { return false }
        for element in matches.allElementsBoundByIndex where element.isHittable { element.tap(); return true }
        return false
    }

    /// A fresh start for every group, so one missed tap cannot spoil the next screenshots.
    @MainActor func openExercise(_ name: String) {
        app.terminate()
        app.launch()
        _ = app.tabBars.firstMatch.waitForExistence(timeout: 20)
        tap(app.staticTexts["Push"])
        tap(app.staticTexts[name])
    }

    @MainActor func openOption(_ name: String) {
        tap(app.buttons["Exercise options"])
        tap(app.buttons[name])
        sleep(1)
    }

    /// Drags the rest dial's knob between two angles (degrees clockwise from the top).
    @MainActor func turnDial(from: Double, to: Double) {
        let dial = app.descendants(matching: .any)["Rest between sets"].firstMatch
        guard dial.waitForExistence(timeout: 3) else { return }
        func point(_ degrees: Double) -> XCUICoordinate {
            let radians = degrees * Double.pi / 180
            return dial.coordinate(withNormalizedOffset: CGVector(dx: 0.5 + 0.4 * sin(radians), dy: 0.5 - 0.4 * cos(radians)))
        }
        point(from).press(forDuration: 0.1, thenDragTo: point(to))
    }

    /// Saving a set without a session asks to start one; "Not Now" closes it. Then the banners get time to leave.
    @MainActor func closeSessionQuestion(shotName: String?) {
        if app.buttons["Not Now"].waitForExistence(timeout: 10) {
            if let shotName { shot(shotName) }
            tap(app.buttons["Not Now"])
        }
        sleep(5)
    }

    /// Every state of the Next target card, dark and light.
    @MainActor func testNextTargetCard() {
        continueAfterFailure = true
        app = XCUIApplication()
        for light in [false, true] {
            prefix = light ? "card-light-" : "card-"
            app.launchArguments = light ? ["-RepforgeDemo", "-RepforgeLight"] : ["-RepforgeDemo"]
            openExercise("Shoulder Press")
            shot("two-sets-no-note")
            for state in ["two-sets-1", "two-sets-done", "bonus-1", "bonus-2"] {
                guard tap(app.buttons["Log a set"]), tap(app.buttons["Save set"]) else { continue }
                closeSessionQuestion(shotName: nil)
                shot(state)
            }
            openExercise("Triceps Pushdown")
            shot("up")
            for state in ["after-1", "after-2", "done"] {
                guard tap(app.buttons["Log a set"]), tap(app.buttons["Save set"]) else { continue }
                closeSessionQuestion(shotName: state == "after-1" ? "session-question" : nil)
                shot(state)
            }
            openExercise("Bench Press")
            shot("more-reps")
            if tap(app.buttons["Log a set"]) {
                for _ in 0..<3 { tap(app.buttons["Decrease repetitions"]) }
                tap(app.buttons["Save set"])
                closeSessionQuestion(shotName: nil)
                shot("short")
            }
            openOption("Edit Exercise")
            if tapButton(containing: "Delete") { shot("delete-question") }
        }
    }

    @MainActor func testNewFeatures() {
        continueAfterFailure = true
        prefix = "new-"
        app = XCUIApplication()
        app.launchArguments = ["-RepforgeDemo"]

        openExercise("Triceps Pushdown")
        shot("next-target-weight-up")
        openExercise("Bench Press")
        shot("next-target-more-reps")
        if tap(app.buttons["Log a set"]) {
            shot("next-target-entry-sheet")
            if tap(app.buttons["Save set"]) {
                shot("session-question")
                tap(app.buttons["Not Now"])
                sleep(4)
                shot("next-target-second-set")
            }
        }

        openExercise("Bench Press")
        if tap(app.buttons["Exercise options"]) { shot("exercise-menu") }
        for (option, name) in [("Edit Exercise", "edit-exercise"), ("Properties", "properties"), ("Muscles", "muscles"),
                               ("About Exercise", "about")] {
            openExercise("Bench Press")
            openOption(option)
            shot(name)
        }

        openExercise("Bench Press")
        openOption("Interset Rest")
        shot("rest-default")
        if tap(app.buttons["Change your default rest"]) {
            shot("rest-info-dial")
            turnDial(from: 108, to: 200)
            shot("rest-info-dial-turned")
            openExercise("Bench Press")
            openOption("Interset Rest")
        }
        if tapButton(containing: "Custom") {
            shot("rest-dial-2min")
            turnDial(from: 108, to: 30)
            shot("rest-dial-quick")
            turnDial(from: 30, to: 80)
            shot("rest-dial-time-efficient")
            turnDial(from: 80, to: 200)
            shot("rest-dial-strength")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
            shot("rest-advice-card")
        }

        openExercise("Bench Press")
        if tap(app.buttons["Multisets"]) {
            shot("multisets-empty")
            if tapButton(containing: "Add Multiset") {
                shot("multiset-templates")
                if tapButton(containing: "Superset") {
                    tap(app.buttons["Bench Press"])
                    tap(app.buttons["Shoulder Press"])
                    shot("superset-picker")
                    if tap(app.buttons["Next"]) {
                        shot("superset-record")
                        if tap(app.buttons["More for Bench Press"]) {
                            shot("multiset-card-menu")
                            if tapButton(containing: "Add Exercise") { shot("multiset-above-below") }
                        }
                    }
                }
            }
        }

        openExercise("Bench Press")
        if tap(app.buttons["Multisets"]) {
            shot("multisets-list")
            if tapButton(containing: "Bench Press + Shoulder Press"), tap(app.buttons["Edit Multiset"]) {
                shot("edit-multiset")
                app.swipeUp()
                if tapButton(containing: "Delete Multiset") { shot("delete-multiset-question") }
            }
        }
        for (template, name) in [("Dropset", "dropset-picker"), ("Custom", "new-multiset-form")] {
            openExercise("Bench Press")
            if tap(app.buttons["Multisets"]), tapButton(containing: "Add Multiset"), tapButton(containing: template) { shot(name) }
        }

        app.terminate()
        app.launch()
        if tap(app.buttons["Settings"], wait: 20) {
            app.swipeUp()
            shot("settings-next-target")
            if tapButton(containing: "Default Interset Rest") {
                shot("settings-rest-dial")
                turnDial(from: 108, to: 200)
                shot("settings-rest-dial-turned")
                if tap(app.buttons["Turn Off"]), tapButton(containing: "Default Interset Rest") { shot("settings-rest-off") }
            }
        }
    }

    /// Settings > Account > Automatic Backup (demo data uses a temporary folder), and the arrow in My Exercises.
    /// Dark and light are separate tests, so that they can run side by side.
    @MainActor func testAutoBackup() { autoBackup(light: false) }

    @MainActor func testAutoBackupLight() { autoBackup(light: true) }

    @MainActor private func autoBackup(light: Bool) {
        continueAfterFailure = false
        prefix = light ? "backup-light-" : "backup-"
        app = XCUIApplication()
        app.launchArguments = light ? ["-RepforgeDemo", "-RepforgeLight"] : ["-RepforgeDemo"]
        app.launch()
        XCTAssertTrue(tap(app.staticTexts["My Exercises"], wait: 20))
        shot("my-exercises")
        XCTAssertTrue(tapButton(containing: "Bench Press"), "The row still opens the exercise")
        XCTAssertTrue(app.buttons["Log a set"].waitForExistence(timeout: 5))
        back()
        back()
        XCTAssertTrue(tap(app.buttons["Settings"]))
        XCTAssertTrue(tap(app.buttons["Account"]))
        shot("account")
        XCTAssertTrue(tapButton(containing: "Automatic Backup"))
        shot("off")
        XCTAssertTrue(tap(app.buttons["Choose Folder"]))
        XCTAssertTrue(app.buttons["Back Up Now"].waitForExistence(timeout: 150))
        let none = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "None yet")).firstMatch
        XCTAssertTrue(none.waitForNonExistence(timeout: 150), "The first backup was saved")
        let times = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "access")).firstMatch
        print("TIMES first", times.label)
        shot("on")
        guard !light else { return }
        // A new start with the setting off, and a folder that already has a backup. It is read first, which takes longer.
        app.terminate()
        app.launch()
        XCTAssertTrue(tap(app.buttons["Settings"], wait: 20))
        XCTAssertTrue(tap(app.buttons["Account"]))
        XCTAssertTrue(tapButton(containing: "Automatic Backup"))
        XCTAssertTrue(tap(app.buttons["Choose Folder"]))
        XCTAssertTrue(app.buttons["Back Up Now"].waitForExistence(timeout: 150))
        XCTAssertTrue(none.waitForNonExistence(timeout: 150), "A folder with an earlier backup works too")
        let far = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "far fewer sets")).firstMatch
        XCTAssertFalse(far.exists, "The same data is not reported as far fewer sets")
        print("TIMES again", times.label)
        shot("again")
    }

    /// Settings > Connect Watch with the pretend watch (WatchLink.swift): choose it, and the set it logs must show up in the app.
    @MainActor func testWatchLink() {
        continueAfterFailure = false
        prefix = "watch-"
        app = XCUIApplication()
        func text(_ part: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
        }
        app.launchArguments = ["-RepforgeDemo"]
        app.launch()
        XCTAssertTrue(tap(app.buttons["Settings"], wait: 20))
        XCTAssertTrue(text("Display").waitForExistence(timeout: 5))
        XCTAssertFalse(text("Connect Watch").exists, "The public app has no watch row")
        shot("settings-public")

        app.terminate()
        app.launchArguments = ["-RepforgeDemo", "-RepforgeDemoWatch"]
        app.launch()
        XCTAssertTrue(tap(app.staticTexts["Push"], wait: 20))
        XCTAssertTrue(tap(app.staticTexts["Bench Press"]))
        XCTAssertTrue(text("Set 1 of 3").waitForExistence(timeout: 5))
        back()
        back()
        XCTAssertTrue(tap(app.buttons["Settings"]))
        shot("settings-row")
        XCTAssertTrue(tapButton(containing: "Connect Watch"))
        shot("not-set-up")
        XCTAssertTrue(tap(app.buttons["Choose Watch"]))
        XCTAssertTrue(text("Demo Watch").waitForExistence(timeout: 5))
        XCTAssertTrue(text("None yet").waitForNonExistence(timeout: 5), "The set of the watch was received")
        shot("connected")
        back()
        dismissSheet()
        XCTAssertTrue(tap(app.staticTexts["Push"]))
        XCTAssertTrue(tap(app.staticTexts["Bench Press"]))
        XCTAssertTrue(text("Set 2 of 3").waitForExistence(timeout: 5))
        shot("set-in-the-app")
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
