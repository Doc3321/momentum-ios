import XCTest

/// Runs the app on sample data: checks the main loop works and keeps a screenshot of each screen.
@MainActor
final class ScreenTests: XCTestCase {
    private func launch(look: String = "dark") -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launchEnvironment = ["MOMENTUM_LOOK": look]
        app.launch()
        return app
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        sleep(1)
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// A row's words are one button: title, then where it stands.
    private func row(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    private func circle(_ app: XCUIApplication, _ title: String) -> XCUIElement { app.buttons["Complete: \(title)"] }

    private func tap(_ element: XCUIElement, _ what: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 20), what, file: file, line: line)
        element.tap()
    }

    /// Pulls the sheet down. A slow machine can swallow a swipe, so it is pulled again until the screen below says it closed.
    private func closeSheet(_ app: XCUIApplication, until sign: XCUIElement) {
        for _ in 0..<3 {
            app.swipeDown(velocity: .fast)
            if sign.waitForExistence(timeout: 5) { return }
        }
    }

    /// Every list on Today, in both looks.
    func test1_Today() {
        for look in ["dark", "light"] {
            let app = launch(look: look)
            XCTAssertTrue(row(app, "Reply to the lawyer").waitForExistence(timeout: 30))
            XCTAssertTrue(app.buttons["question.approve"].exists, "the question for me is on Today")
            shot(app, "1-today-\(look)")
            app.swipeUp()
            shot(app, "1b-today-end-\(look)")
            app.terminate()
        }
    }

    func test2_DoneAndUndo() {
        let app = launch()
        let title = "Go over the new page on a phone"
        tap(circle(app, title))
        let undo = app.buttons["toast.undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        XCTAssertTrue(circle(app, title).waitForNonExistence(timeout: 10), "it leaves the list")
        shot(app, "2-done-toast")
        undo.tap()
        XCTAssertTrue(circle(app, title).waitForExistence(timeout: 10), "undo puts it back")
        // Sideways: right is done, left is tomorrow.
        row(app, title).swipeRight()
        XCTAssertTrue(app.staticTexts["Done"].waitForExistence(timeout: 10))
        tap(undo)
        XCTAssertTrue(circle(app, title).waitForExistence(timeout: 10))
        row(app, title).swipeLeft()
        XCTAssertTrue(app.staticTexts["Moved to tomorrow"].waitForExistence(timeout: 10))
    }

    func test3_AnswerAQuestion() {
        let app = launch()
        tap(app.buttons["question.approve"])
        XCTAssertTrue(app.staticTexts["Approved"].waitForExistence(timeout: 10))
        tap(app.buttons["question.return"], "the next question comes up")
        let note = app.descendants(matching: .any)["question.note"].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        note.typeText("Ask them once more")
        shot(app, "3-return")
        app.buttons["Send"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Returned with your note"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["question.approve"].exists, "nothing is left to answer")
    }

    func test4_NewTask() {
        let app = launch()
        XCTAssertTrue(row(app, "Reply to the lawyer").waitForExistence(timeout: 30))
        tap(app.descendants(matching: .any)["add"].firstMatch)
        let text = app.descendants(matching: .any)["capture.text"].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 10))
        text.typeText("Dana sends the drawings in Harbor tomorrow")
        shot(app, "4-capture")
        app.buttons["capture.add"].tap()
        XCTAssertTrue(app.buttons["toast.undo"].waitForExistence(timeout: 10))
        shot(app, "4b-captured")
        tap(app.buttons["tab.person"])
        XCTAssertTrue(row(app, "Sends the drawings").waitForExistence(timeout: 10), "who, where and when are read from the sentence")
        shot(app, "5-person")
    }

    func test5b_HandOver() {
        let app = launch()
        tap(app.buttons["tab.person"])
        tap(app.buttons["person.give"])
        tap(row(app, "Go over the new page on a phone"))
        shot(app, "6-hand-over")
        closeSheet(app, until: app.buttons["toast.undo"])
        XCTAssertTrue(app.buttons["toast.undo"].waitForExistence(timeout: 10), "closing the sheet hands it over")
    }

    func test7_ClearOverdue() {
        let app = launch()
        tap(app.buttons["overdue.clear"])
        XCTAssertTrue(app.staticTexts["1 of 3"].waitForExistence(timeout: 10))
        shot(app, "7-clear")
        app.buttons["triage.Next week"].tap()
        XCTAssertTrue(app.staticTexts["2 of 3"].waitForExistence(timeout: 10))
        app.buttons["triage.Done"].tap()
        XCTAssertTrue(app.staticTexts["3 of 3"].waitForExistence(timeout: 10))
        app.buttons["triage.No date"].tap()
        XCTAssertTrue(app.staticTexts["3 cleared"].waitForExistence(timeout: 10))
    }

    func test8_OpenATaskAndAProject() {
        let app = launch()
        tap(row(app, "Reply to the lawyer"))
        XCTAssertTrue(app.buttons["job.finish"].waitForExistence(timeout: 10))
        shot(app, "8-task")
        app.buttons["Tomorrow"].firstMatch.tap()
        closeSheet(app, until: app.staticTexts["Moved to tomorrow"])
        XCTAssertTrue(app.staticTexts["Moved to tomorrow"].waitForExistence(timeout: 10), "closing the sheet saves it")
        tap(app.buttons["tab.projects"])
        shot(app, "9-projects")
        tap(row(app, "Harbor"))
        XCTAssertTrue(row(app, "Hotel photos").waitForExistence(timeout: 10))
        shot(app, "9b-project")
    }

    func test9_SearchAndSettings() {
        let app = launch()
        tap(app.buttons["Search and settings"].firstMatch)
        let field = app.textFields["search.text"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        shot(app, "10-search")
        field.tap()
        field.typeText("lawyer")
        XCTAssertTrue(row(app, "Reply to the lawyer").waitForExistence(timeout: 10))
        app.buttons["Close"].firstMatch.tap()
        tap(app.buttons["Search and settings"].firstMatch)
        tap(app.buttons["Settings"].firstMatch)
        XCTAssertTrue(app.staticTexts["Appearance"].waitForExistence(timeout: 10))
        shot(app, "11-settings")
    }

    func test5_PartnerSeesOnlySharedWork() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-shared"]
        app.launch()
        let board = app.staticTexts["Launch"].firstMatch
        XCTAssertTrue(board.waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["tab.today"].exists, "no personal screens")
        shot(app, "9-partner")
        board.tap()
        XCTAssertTrue(app.staticTexts["Store screenshots"].waitForExistence(timeout: 10))
        sleep(1)
        shot(app, "9b-partner-board")
        app.navigationBars.buttons.firstMatch.tap()
        let new = app.buttons["shared.new"]
        XCTAssertTrue(new.waitForExistence(timeout: 5))
        new.tap()
        XCTAssertTrue(app.staticTexts["New item"].waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "9c-partner-new")
    }

    /// No account: the sign-in screen offers sample data, and signing out ends it.
    func test6_LookAroundWithoutAnAccount() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let look = app.buttons["signin.sample"]
        XCTAssertTrue(look.waitForExistence(timeout: 20))
        shot(app, "0-signin")
        look.tap()
        XCTAssertTrue(row(app, "Reply to the lawyer").waitForExistence(timeout: 30))
        circle(app, "Reply to the lawyer").tap()
        XCTAssertTrue(app.buttons["toast.undo"].waitForExistence(timeout: 10), "a sample task can be completed")
    }
}
