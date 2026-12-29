import XCTest

final class OpenSheetUITests: UITestCase {
    @MainActor
    func testOpenFormIsStillThereAfterTheAppLockedInTheBackground() {
        let app = launchUnlocked(arguments: ["--locks-at-once"])
        openNewCard(in: app)
        type("Reisekarte", into: app.textFields["card.name"])
        type("4242424242424242", into: app.textFields["card.number"])

        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        XCTAssertTrue(app.secureTextFields["lock.password"].waitForExistence(timeout: 5), "The app locked while it was away")
        XCTAssertFalse(app.textFields["card.name"].exists, "Nothing of the form is in reach while the app is locked")
        XCTAssertFalse(app.textFields["card.number"].exists)
        XCTAssertFalse(app.buttons["card.save"].exists)
        XCTAssertFalse(app.buttons["list.add"].exists)

        unlock(app)
        XCTAssertTrue(app.textFields["card.name"].waitForExistence(timeout: 5), "The form is where it was left")
        XCTAssertEqual(app.textFields["card.name"].value as? String, "Reisekarte")
        XCTAssertEqual(app.textFields["card.number"].value as? String, "4242 4242 4242 4242")
        app.buttons["card.save"].tap()
        XCTAssertTrue(cardRow(endingIn: "4242", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Reisekarte"].exists)
    }

    @MainActor
    func testRecoveryCheckKeepsItsWordsAndWhatWasTypedWhileTheAppIsLeft() {
        let app = launch(reset: true, arguments: ["--device-has-no-passcode", "--locks-at-once"], sheetIsKept: false)
        createPassword(in: app)
        app.buttons["setup.finish"].tap()
        app.buttons["setup.recovery.show"].tap()
        confirmWithAppPassword(in: app)
        let words = shownWords(in: app)
        scroll(to: app.buttons["recovery.check"], in: app)
        app.buttons["recovery.check"].tap()
        let positions = { (0..<3).map { app.staticTexts["recovery.check.position.\($0)"].label } }
        XCTAssertTrue(app.staticTexts["recovery.check.position.0"].waitForExistence(timeout: 5))
        let asked = positions()
        let answers = asked.map { words[Int($0.filter(\.isNumber))! - 1] }
        type(answers[0], into: app.textFields["recovery.check.word.0"])

        // Away to look at the sheet, long enough for the app to lock.
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        XCTAssertTrue(app.secureTextFields["lock.password"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.textFields["recovery.check.word.0"].exists)
        unlock(app)

        XCTAssertTrue(app.textFields["recovery.check.word.0"].waitForExistence(timeout: 5), "The check is where it was left")
        XCTAssertEqual(positions(), asked, "It asks for the same words as before")
        XCTAssertEqual(app.textFields["recovery.check.word.0"].value as? String, answers[0])
        type(answers[1], into: app.textFields["recovery.check.word.1"])
        type(answers[2], into: app.textFields["recovery.check.word.2"])
        app.buttons["recovery.check.submit"].tap()
        XCTAssertTrue(app.buttons["recovery.continue"].waitForExistence(timeout: 5))
        app.buttons["recovery.continue"].tap()
        XCTAssertTrue(app.buttons["list.add"].waitForExistence(timeout: 5))

        // A page that shows the vault key does not show it again by itself after a lock.
        app.buttons["list.settings"].tap()
        app.buttons["settings.recoverySheet"].tap()
        confirmWithAppPassword(in: app)
        XCTAssertEqual(shownWords(in: app), words)
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        unlock(app)
        XCTAssertTrue(app.buttons["recovery.showAgain"].waitForExistence(timeout: 5))
        XCTAssertFalse(secretWords(in: app).exists)
        XCTAssertFalse(app.buttons["recovery.share"].exists)
        app.buttons["recovery.showAgain"].tap()
        confirmWithAppPassword(in: app)
        XCTAssertEqual(shownWords(in: app), words)
    }
}
