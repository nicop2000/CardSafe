import XCTest

final class WordFieldUITests: UITestCase {
    @MainActor
    func testWordFieldsMoveOnGoBackAndMarkWhatIsNoWord() {
        let first = launchUnlocked()
        first.terminate()
        let app = launch(reset: false, arguments: ["--device-lacks-secret"])
        XCTAssertTrue(app.staticTexts["lock.secret.instruction"].waitForExistence(timeout: 5))
        let field = { (index: Int) in app.textFields["lock.secret.word.\(index)"] }

        typeWords("abst", into: "lock.secret", in: app)
        expect("abst", in: field(0), "Nothing is written out while it is typed")
        XCTAssertTrue(app.buttons["abstract"].waitForExistence(timeout: 5), "The word it can become is offered above the keyboard")
        field(0).typeText("\n")
        expect("abstract", in: field(0))
        expect("Wort 1", as: "label", in: field(0))

        // The keyboard is in the second field now.
        app.typeText("xyz ")
        expect("xyz", in: field(1))
        expect("Wort 2, kein Wort der Liste", as: "label", in: field(1))
        expect("1 von 24 Wörtern", as: "label", in: app.staticTexts["lock.secret.count"])

        // The delete key in the empty third field goes back into the second.
        app.typeText(XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue)
        expect("x", in: field(1))
        app.typeText(XCUIKeyboardKey.delete.rawValue + "zo")
        XCTAssertTrue(app.buttons["zone"].waitForExistence(timeout: 5))
        app.buttons["zone"].tap()
        expect("zone", in: field(1))
        expect("Wort 2", as: "label", in: field(1))
        app.typeText("zoo")
        expect("zoo", in: field(2), "Choosing a word moves on as well")
        keepScreenshot(named: "Word fields while typing")

        // A field in the last row is not behind the keyboard while it has the cursor.
        app.swipeUp()
        field(22).tap()
        app.typeText("ab")
        XCTAssertTrue(field(22).isHittable)
        XCTAssertTrue(app.buttons["abandon"].waitForExistence(timeout: 5))
        keepScreenshot(named: "Word fields, last row")
        XCTAssertFalse(app.buttons["lock.secret.submit"].isEnabled)
    }

    @MainActor
    func testAllWordsPastedIntoOneFieldAreDealtOut() {
        let first = launchUnlocked()
        first.terminate()
        let app = launch(reset: false, arguments: ["--device-lacks-secret"])
        let field = app.textFields["lock.secret.word.2"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))

        UIPasteboard.general.string = (["zoo", "zone"] + Array(repeating: "abandon", count: 21) + ["art"]).joined(separator: " ")
        app.textFields["lock.secret.word.0"].tap()
        app.textFields["lock.secret.word.0"].press(forDuration: 1.2)
        let paste = app.menuItems["Einsetzen"]
        if !paste.waitForExistence(timeout: 3) {
            // The long press sometimes only places the cursor. A tap on the field that has it brings the menu.
            app.textFields["lock.secret.word.0"].tap()
        }
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        paste.tap()
        // iOS asks before an app reads what another one has copied.
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons
            .matching(NSPredicate(format: "label CONTAINS[c] %@", "erlauben")).firstMatch
        if allow.waitForExistence(timeout: 3) {
            allow.tap()
        }

        waitForWords(24, in: "lock.secret", of: app)
        XCTAssertEqual(app.textFields["lock.secret.word.0"].value as? String, "zoo")
        XCTAssertEqual(field.value as? String, "abandon")
        XCTAssertEqual(app.textFields["lock.secret.word.23"].value as? String, "art")
        XCTAssertTrue(app.buttons["lock.secret.submit"].isEnabled)
    }
}
