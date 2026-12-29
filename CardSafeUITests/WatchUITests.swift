import XCTest

final class WatchUITests: UITestCase {
    @MainActor
    func testWatchStaysOffUntilTheExplanationWasShownAndThePasswordEntered() {
        // A simulator cannot pair a watch, so the app is given one that lives in its own process.
        let app = launchUnlocked(arguments: ["--watch-in-reach"])
        app.buttons["list.settings"].tap()
        let toggle = app.switches["settings.watch"]
        scroll(to: toggle, in: app)
        XCTAssertEqual(toggle.value as? String, "0", "The watch is off until the user switches it on")

        // The switch only turns on with the password, so a second tap merely asks for the explanation again.
        let explanation = app.staticTexts["Was die freigegebenen Einträge schützt"]
        tap(toggle.switches.firstMatch, until: explanation)
        XCTAssertTrue(explanation.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Die Watch speichert nichts"].exists)
        XCTAssertTrue(app.staticTexts["So schaltest du sie wieder aus"].exists)
        let field = app.secureTextFields["watch.password"]
        scroll(to: field, in: app)
        type("falsch-9999", into: field)
        app.buttons["watch.switchOn"].tap()
        XCTAssertTrue(app.staticTexts["Falsches Passwort. Bitte versuche es erneut."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["watch.done"].exists)

        type(password, into: field)
        app.buttons["watch.switchOn"].tap()
        XCTAssertTrue(app.buttons["watch.done"].waitForExistence(timeout: 5))
        app.buttons["watch.done"].tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "1")

        app.buttons["settings.close"].tap()
        addNote(title: "Wallet", content: "apfel birne kirsche", in: app)
        app.collectionViews.staticTexts["Wallet"].tap()
        XCTAssertTrue(app.switches["entry.watch"].waitForExistence(timeout: 5), "An entry can be marked once the watch is on")
        XCTAssertEqual(app.switches["entry.watch"].value as? String, "0", "No entry is marked by itself")
    }
}
