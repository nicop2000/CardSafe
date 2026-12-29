import XCTest

final class CardUITests: UITestCase {
    @MainActor
    func testAddedCardSurvivesRelaunch() {
        let app = launchUnlocked()
        addCard(number: "4242424242424242", in: app)
        XCTAssertTrue(cardRow(endingIn: "4242", in: app).appears(within: 5))

        app.terminate()
        let relaunched = launch(reset: false)
        unlock(relaunched)
        XCTAssertTrue(cardRow(endingIn: "4242", in: relaunched).appears(within: 5))
    }

    @MainActor
    func testSaveNeedsNameOrNumber() {
        let app = launchUnlocked()
        openNewCard(in: app)

        XCTAssertTrue(app.buttons["card.save"].appears(within: 5))
        XCTAssertFalse(app.buttons["card.save"].isEnabled)

        type("4242424242424242", into: app.textFields["card.number"])
        XCTAssertTrue(app.buttons["card.save"].isEnabled)
    }

    @MainActor
    func testCardNumberIsGroupedWhileTyping() {
        let app = launchUnlocked()
        openNewCard(in: app)
        let field = app.textFields["card.number"]

        type("4539148803436467", into: field)
        expect("4539 1488 0343 6467", in: field)

        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 16) + "371449635398431")
        expect("3714 496353 98431", in: field)
    }

    @MainActor
    func testCancelDiscardsNewCard() {
        let app = launchUnlocked()
        openNewCard(in: app)
        type("4242424242424242", into: app.textFields["card.number"])
        app.buttons["card.cancel"].tap()

        XCTAssertTrue(app.buttons["list.addFirst"].appears(within: 5))
        XCTAssertFalse(cardRow(endingIn: "4242", in: app).exists)

        app.terminate()
        let relaunched = launch(reset: false)
        unlock(relaunched)
        XCTAssertTrue(relaunched.buttons["list.addFirst"].appears(within: 5))
    }

    @MainActor
    func testEditCardShowsNewNameInDetailAndList() {
        let app = launchUnlocked()
        addCard(number: "4242424242424242", in: app)
        cardRow(endingIn: "4242", in: app).tap()

        // With Face ID enrolled, a confirmation would stand in front of the form until a face is shown.
        SimulatorBiometrics.enroll()
        app.buttons["card.edit"].tap()
        type("Reisekarte", into: app.textFields["card.name"])
        app.buttons["card.save"].tap()

        XCTAssertTrue(app.navigationBars["Reisekarte"].appears(within: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Reisekarte"].appears(within: 5))
    }

    @MainActor
    func testCardNumberIsMaskedUntilRevealed() {
        let app = launchUnlocked()
        addCard(number: "4242424242424242", in: app)
        cardRow(endingIn: "4242", in: app).tap()

        XCTAssertTrue(app.buttons["Anzeigen"].firstMatch.appears(within: 5))
        XCTAssertFalse(app.staticTexts["4242 4242 4242 4242"].exists)

        app.buttons["Anzeigen"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["4242 4242 4242 4242"].appears(within: 5))
    }

    @MainActor
    func testOnlyOneValueOfACardIsReadableAtATime() {
        let app = launchUnlocked()
        openNewCard(in: app)
        type("4242424242424242", into: app.textFields["card.number"])
        type("123", into: app.secureTextFields["card.cvv"])
        app.buttons["card.save"].tap()
        cardRow(endingIn: "4242", in: app).tap()

        // With Face ID enrolled, a confirmation would stand in front of the CVV until a face is shown.
        SimulatorBiometrics.enroll()
        let show = app.buttons.matching(NSPredicate(format: "label == %@", "Anzeigen"))
        XCTAssertTrue(show.firstMatch.appears(within: 5))
        XCTAssertEqual(show.count, 2)
        show.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts["4242 4242 4242 4242"].appears(within: 5))
        XCTAssertFalse(app.staticTexts["123"].exists)

        show.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["123"].appears(within: 5), "The CVV needs no confirmation")
        XCTAssertFalse(app.staticTexts["4242 4242 4242 4242"].exists, "Showing one value hides the other")
        XCTAssertEqual(show.count, 1)
    }

    @MainActor
    func testDeleteCard() {
        let app = launchUnlocked()
        addCard(number: "4242424242424242", in: app)
        let row = cardRow(endingIn: "4242", in: app)
        XCTAssertTrue(row.appears(within: 5))

        row.swipeLeft()
        app.buttons["Löschen"].firstMatch.tap()
        XCTAssertTrue(app.alerts.firstMatch.appears(within: 5))
        app.alerts.buttons["Löschen"].tap()

        XCTAssertTrue(row.disappears(within: 5))
    }
}
