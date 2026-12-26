import XCTest

/// The exercise library: search with pictures, details, About Exercise and choosing another exercise.
extension ScreenshotTests {
    @MainActor func testLibrary() { library(light: false) }
    @MainActor func testLibraryLight() { library(light: true) }

    @MainActor private func library(light: Bool) {
        continueAfterFailure = true
        prefix = light ? "library-light-" : "library-"
        app = XCUIApplication()
        app.launchArguments = light ? ["-RepforgeDemo", "-RepforgeLight"] : ["-RepforgeDemo"]

        // Known by its name, without any link.
        openExercise("Bench Press")
        openOption("About Exercise")
        XCTAssertTrue(app.buttons["Finish"].waitForExistence(timeout: 5), "No pictures on About Exercise")
        app.buttons["Start"].tap()
        shot("about-start")
        tap(app.buttons["Finish"])
        shot("about-finish")
        app.swipeUp()
        shot("about-steps")
        app.swipeUp()
        shot("about-end")
        if tap(app.buttons["Choose Another Exercise"]) {
            shot("choose")
            let field = app.searchFields.firstMatch
            if tap(field) {
                field.typeText("floor press")
                shot("choose-search")
                XCTAssertTrue(tapButton(containing: "Floor Press"), "Nothing to choose")
                XCTAssertTrue(app.navigationBars["Choose Exercise"].waitForNonExistence(timeout: 10), "The choice was not saved")
                XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Floor Press'")).firstMatch.exists, "Still the old pictures")
                shot("chosen")
            }
        }

        app.terminate()
        app.launch()
        _ = app.tabBars.firstMatch.waitForExistence(timeout: 20)
        tap(app.staticTexts["My Exercises"])
        let search = app.textFields["Search exercises"]
        XCTAssertTrue(tap(search), "No search field")
        shot("search-empty")
        let all = app.staticTexts["All Exercises"]
        for _ in 0..<15 where !all.exists { app.swipeUp() }
        XCTAssertTrue(all.exists, "The whole library is not listed")
        app.swipeUp()
        shot("all-exercises")
        tap(search)
        search.typeText("cable chest")
        shot("search-results")
        XCTAssertTrue(tap(app.buttons["About Cable Fly"]), "Cable Fly not found")
        shot("detail")
        XCTAssertTrue(tapButton(containing: "Add to My Exercises"), "Cannot add")
        sleep(2)
        shot("added")
    }
}
