import XCTest

final class NoteUITests: UITestCase {
    @MainActor
    func testNoteStaysHiddenUntilRevealedAndSurvivesLock() {
        let app = launchUnlocked()
        addNote(title: "Wallet", content: "apfel birne kirsche", in: app)

        app.collectionViews.staticTexts["Wallet"].tap()
        XCTAssertFalse(app.staticTexts["apfel birne kirsche"].exists)
        app.buttons["Anzeigen"].tap()
        XCTAssertTrue(app.staticTexts["apfel birne kirsche"].waitForExistence(timeout: 5))

        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["list.lock"].tap()
        unlock(app)
        XCTAssertTrue(app.collectionViews.staticTexts["Wallet"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testEditAndDeleteNote() {
        let app = launchUnlocked()
        addNote(title: "Wallet", content: "apfel birne kirsche", in: app)
        app.collectionViews.staticTexts["Wallet"].tap()

        app.buttons["note.edit"].tap()
        let title = app.textFields["note.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText(" 2")
        app.buttons["note.save"].tap()
        XCTAssertTrue(app.navigationBars["Wallet 2"].waitForExistence(timeout: 5))

        app.buttons["note.delete"].tap()
        app.alerts.buttons["Löschen"].tap()
        XCTAssertTrue(app.buttons["list.addFirst"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testNoteNeedsTitleAndContent() {
        let app = launchUnlocked()
        openNewNote(in: app)
        type("Wallet", into: app.textFields["note.title"])

        XCTAssertFalse(app.buttons["note.save"].isEnabled)
    }
}
