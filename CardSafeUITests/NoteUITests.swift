import XCTest

final class NoteUITests: UITestCase {
    @MainActor
    func testNoteStaysHiddenUntilRevealedAndSurvivesLock() {
        let app = launchUnlocked()
        addNote(title: "Wallet", content: "apfel birne kirsche", in: app)

        app.collectionViews.staticTexts["Wallet"].tap()
        XCTAssertFalse(app.staticTexts["apfel birne kirsche"].exists)
        app.buttons["Anzeigen"].tap()
        XCTAssertTrue(app.staticTexts["apfel birne kirsche"].appears(within: 5))

        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["list.lock"].tap()
        unlock(app)
        XCTAssertTrue(app.collectionViews.staticTexts["Wallet"].appears(within: 5))
    }

    @MainActor
    func testEditAndDeleteNote() {
        let app = launchUnlocked()
        addNote(title: "Wallet", content: "apfel birne kirsche", in: app)
        app.collectionViews.staticTexts["Wallet"].tap()

        app.buttons["note.edit"].tap()
        let title = app.textFields["note.title"]
        XCTAssertTrue(title.appears(within: 5))
        title.tap()
        title.typeText(" 2")
        app.buttons["note.save"].tap()
        XCTAssertTrue(app.navigationBars["Wallet 2"].appears(within: 5))

        app.buttons["note.delete"].tap()
        app.alerts.buttons["Löschen"].tap()
        XCTAssertTrue(app.buttons["list.addFirst"].appears(within: 5))
    }

    @MainActor
    func testNoteNeedsTitleAndContent() {
        let app = launchUnlocked()
        openNewNote(in: app)
        type("Wallet", into: app.textFields["note.title"])

        XCTAssertFalse(app.buttons["note.save"].isEnabled)
    }
}
