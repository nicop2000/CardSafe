import XCTest

final class CardSafeUITests: XCTestCase {
    private let password = "Tisch-4821"

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        SimulatorBiometrics.unenroll()
    }

    override func tearDownWithError() throws {
        SimulatorBiometrics.unenroll()
    }

    // MARK: - Setup and lock

    @MainActor
    func testSetupRejectsMismatchedPasswords() {
        let app = launch(reset: true)
        type("Tisch-4821", into: app.secureTextFields["setup.password"])
        type("Tisch-9999", into: app.secureTextFields["setup.confirm"])
        app.buttons["setup.save"].tap()

        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        app.alerts.buttons.firstMatch.tap()
        XCTAssertTrue(app.secureTextFields["setup.password"].exists)
        XCTAssertFalse(app.secureTextFields["lock.password"].exists)
    }

    @MainActor
    func testSetupShowsPasswordStrength() {
        let app = launch(reset: true)
        let field = app.secureTextFields["setup.password"]
        let strength = app.staticTexts["setup.strength"]

        type("12345678", into: field)
        XCTAssertTrue(strength.waitForExistence(timeout: 5))
        XCTAssertEqual(strength.label, "Schwach")

        field.typeText("-Tisch")
        XCTAssertEqual(strength.label, "Stark")
    }

    @MainActor
    func testWeakPasswordNeedsExplicitConsent() {
        let app = launch(reset: true)
        type("12345678", into: app.secureTextFields["setup.password"])
        type("12345678", into: app.secureTextFields["setup.confirm"])
        XCTAssertFalse(app.buttons["setup.save"].isEnabled)

        app.buttons["setup.acceptWeak"].tap()
        app.buttons["setup.save"].tap()

        XCTAssertTrue(app.buttons["list.addFirst"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSetupExplainsHowToAddASecondDevice() {
        let app = launch(reset: true)
        app.buttons["setup.otherDevice"].tap()

        XCTAssertTrue(app.navigationBars["Weiteres Gerät einrichten"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Suche nach deinen Daten …"].exists)
        app.buttons["guide.close"].tap()
        XCTAssertTrue(app.secureTextFields["setup.password"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSetupRejectsShortPassword() {
        let app = launch(reset: true)
        type("1234567", into: app.secureTextFields["setup.password"])
        type("1234567", into: app.secureTextFields["setup.confirm"])
        app.buttons["setup.save"].tap()

        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        app.alerts.buttons.firstMatch.tap()
        XCTAssertTrue(app.secureTextFields["setup.password"].exists)
        XCTAssertFalse(app.buttons["list.add"].exists)
    }

    @MainActor
    func testSetupUnlocksAndWrongPasswordKeepsAppLocked() {
        let app = launch(reset: true)
        setUpPassword(in: app)
        XCTAssertTrue(app.buttons["list.add"].waitForExistence(timeout: 5))
        app.buttons["list.lock"].tap()

        type("wrong", into: app.secureTextFields["lock.password"])
        app.buttons["lock.unlock"].tap()

        XCTAssertTrue(app.staticTexts["lock.error"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["list.add"].exists)

        unlock(app)
        XCTAssertTrue(app.buttons["list.add"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testLockButtonLocksApp() {
        let app = launchUnlocked()
        app.buttons["list.lock"].tap()

        XCTAssertTrue(app.secureTextFields["lock.password"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["list.add"].exists)
    }

    @MainActor
    func testLocksAfterTimeInBackground() {
        let app = launchUnlocked()

        XCUIDevice.shared.press(.home)
        sleep(1)
        app.activate()
        XCTAssertTrue(app.buttons["list.add"].waitForExistence(timeout: 5), "A short absence must not lock the app")

        XCUIDevice.shared.press(.home)
        sleep(8)
        app.activate()
        XCTAssertTrue(app.secureTextFields["lock.password"].waitForExistence(timeout: 5), "The app must be locked after the grace period")
        XCTAssertFalse(app.buttons["list.add"].exists)
    }

    @MainActor
    func testForgotPasswordWipesCardsAfterAuthentication() {
        let app = launchUnlocked()
        addCard(number: "4242424242424242", in: app)
        app.buttons["list.lock"].tap()
        SimulatorBiometrics.enroll()

        app.buttons["lock.forgotPassword"].tap()
        app.buttons["Ja, Passwort zurücksetzen"].tap()
        allowFaceIDIfAsked()
        sleep(2)
        SimulatorBiometrics.matchFace()

        XCTAssertTrue(app.secureTextFields["setup.password"].waitForExistence(timeout: 10))
        setUpPassword(in: app)
        XCTAssertTrue(app.buttons["list.add"].waitForExistence(timeout: 5))
        XCTAssertFalse(cardRow(endingIn: "4242", in: app).exists)
    }

    @MainActor
    func testForgotPasswordKeepsCardsWithoutAuthentication() {
        let app = launchUnlocked()
        addCard(number: "4242424242424242", in: app)
        app.buttons["list.lock"].tap()
        SimulatorBiometrics.enroll()

        app.buttons["lock.forgotPassword"].tap()
        app.buttons["Ja, Passwort zurücksetzen"].tap()
        allowFaceIDIfAsked()
        sleep(2)
        app.terminate()
        SimulatorBiometrics.unenroll()

        let relaunched = launch(reset: false)
        unlock(relaunched)
        XCTAssertTrue(cardRow(endingIn: "4242", in: relaunched).waitForExistence(timeout: 5))
    }

    @MainActor
    func testFaceIDUnlocksAfterPasswordWasUsedOnce() {
        SimulatorBiometrics.enroll()
        let app = launchUnlocked()
        addCard(number: "4242424242424242", in: app)
        app.buttons["list.lock"].tap()

        app.buttons["faceid"].tap()
        allowFaceIDIfAsked()
        sleep(2)
        SimulatorBiometrics.matchFace()

        XCTAssertTrue(cardRow(endingIn: "4242", in: app).waitForExistence(timeout: 10))
    }

    @MainActor
    func testFaceIDMismatchKeepsAppLocked() {
        SimulatorBiometrics.enroll()
        let app = launchUnlocked()
        app.buttons["list.lock"].tap()

        app.buttons["faceid"].tap()
        allowFaceIDIfAsked()
        sleep(2)
        SimulatorBiometrics.rejectFace()
        sleep(3)

        XCTAssertFalse(app.buttons["list.add"].exists)
    }

    @MainActor
    func testFaceIDIsNotOfferedWithoutEnrollment() {
        let app = launchUnlocked()
        app.buttons["list.lock"].tap()

        XCTAssertTrue(app.secureTextFields["lock.password"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["faceid"].exists)
    }

    // MARK: - Cards

    @MainActor
    func testAddedCardSurvivesRelaunch() {
        let app = launchUnlocked()
        addCard(number: "4242424242424242", in: app)
        XCTAssertTrue(cardRow(endingIn: "4242", in: app).waitForExistence(timeout: 5))

        app.terminate()
        let relaunched = launch(reset: false)
        unlock(relaunched)
        XCTAssertTrue(cardRow(endingIn: "4242", in: relaunched).waitForExistence(timeout: 5))
    }

    @MainActor
    func testSaveNeedsNameOrNumber() {
        let app = launchUnlocked()
        app.buttons["list.add"].tap()
        app.buttons["list.addCard"].tap()

        XCTAssertTrue(app.buttons["card.save"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["card.save"].isEnabled)

        type("4242424242424242", into: app.textFields["card.number"])
        XCTAssertTrue(app.buttons["card.save"].isEnabled)
    }

    @MainActor
    func testCancelDiscardsNewCard() {
        let app = launchUnlocked()
        app.buttons["list.add"].tap()
        app.buttons["list.addCard"].tap()
        type("4242424242424242", into: app.textFields["card.number"])
        app.buttons["card.cancel"].tap()

        XCTAssertTrue(app.buttons["list.addFirst"].waitForExistence(timeout: 5))
        XCTAssertFalse(cardRow(endingIn: "4242", in: app).exists)

        app.terminate()
        let relaunched = launch(reset: false)
        unlock(relaunched)
        XCTAssertTrue(relaunched.buttons["list.addFirst"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testEditCardShowsNewNameInDetailAndList() {
        let app = launchUnlocked()
        addCard(number: "4242424242424242", in: app)
        cardRow(endingIn: "4242", in: app).tap()

        tapAndConfirmWithFaceID(app.buttons["card.edit"])
        type("Reisekarte", into: app.textFields["card.name"])
        app.buttons["card.save"].tap()

        XCTAssertTrue(app.navigationBars["Reisekarte"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Reisekarte"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testCardNumberIsMaskedUntilRevealed() {
        let app = launchUnlocked()
        addCard(number: "4242424242424242", in: app)
        cardRow(endingIn: "4242", in: app).tap()

        XCTAssertTrue(app.buttons["Anzeigen"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["4242 4242 4242 4242"].exists)

        app.buttons["Anzeigen"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["4242 4242 4242 4242"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testDeleteCard() {
        let app = launchUnlocked()
        addCard(number: "4242424242424242", in: app)
        let row = cardRow(endingIn: "4242", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))

        row.swipeLeft()
        app.buttons["Löschen"].firstMatch.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        app.alerts.buttons["Löschen"].tap()

        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
    }

    // MARK: - Settings

    @MainActor
    func testChangePassword() {
        let app = launchUnlocked()
        app.buttons["list.settings"].tap()
        app.buttons["settings.changePassword"].tap()
        type(password, into: app.secureTextFields["settings.currentPassword"])
        app.buttons["settings.confirmPassword"].tap()

        type("Lampe-5678", into: app.secureTextFields["setup.password"])
        type("Lampe-5678", into: app.secureTextFields["setup.confirm"])
        app.buttons["setup.save"].tap()
        app.buttons["settings.close"].tap()
        app.buttons["list.lock"].tap()

        type(password, into: app.secureTextFields["lock.password"])
        app.buttons["lock.unlock"].tap()
        XCTAssertTrue(app.staticTexts["lock.error"].waitForExistence(timeout: 5), "The old password must no longer work")

        type("Lampe-5678", into: app.secureTextFields["lock.password"])
        app.buttons["lock.unlock"].tap()
        XCTAssertTrue(app.buttons["list.add"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testImmediateAutoLockLocksAfterShortAbsence() {
        let app = launchUnlocked()
        app.buttons["list.settings"].tap()
        app.buttons["settings.autoLock"].tap()
        app.buttons["Sofort"].tap()
        app.buttons["settings.close"].tap()

        XCUIDevice.shared.press(.home)
        sleep(1)
        app.activate()

        XCTAssertTrue(app.secureTextFields["lock.password"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["list.add"].exists)
    }

    @MainActor
    func testTurningOffBiometricsRemovesFaceIDUnlock() {
        SimulatorBiometrics.enroll()
        let app = launchUnlocked()
        app.buttons["list.settings"].tap()
        app.switches["settings.biometrics"].switches.firstMatch.tap()
        app.buttons["settings.close"].tap()
        app.buttons["list.lock"].tap()

        XCTAssertTrue(app.secureTextFields["lock.password"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["faceid"].exists)
    }

    @MainActor
    func testDeleteAllDataReturnsToSetup() {
        let app = launchUnlocked()
        addCard(number: "4242424242424242", in: app)
        SimulatorBiometrics.enroll()
        app.buttons["list.settings"].tap()
        app.buttons["settings.deleteAll"].tap()
        app.buttons["Alles löschen"].tap()
        allowFaceIDIfAsked()
        sleep(2)
        SimulatorBiometrics.matchFace()

        XCTAssertTrue(app.secureTextFields["setup.password"].waitForExistence(timeout: 10))
        setUpPassword(in: app)
        XCTAssertTrue(app.buttons["list.addFirst"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testDeleteCardFromDetail() {
        let app = launchUnlocked()
        addCard(number: "4242424242424242", in: app)
        cardRow(endingIn: "4242", in: app).tap()

        app.swipeUp()
        app.buttons["detail.delete"].tap()
        app.alerts.buttons["Löschen"].tap()

        XCTAssertTrue(app.buttons["list.addFirst"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testFiveWrongPasswordsBlockFurtherAttempts() {
        let app = launchUnlocked()
        app.buttons["list.lock"].tap()

        for _ in 1...5 {
            type("wrong", into: app.secureTextFields["lock.password"])
            app.buttons["lock.unlock"].tap()
            XCTAssertTrue(app.staticTexts["lock.error"].exists || app.staticTexts["lock.lockout"].waitForExistence(timeout: 5))
        }

        XCTAssertTrue(app.staticTexts["lock.lockout"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.secureTextFields["lock.password"].isEnabled)
        XCTAssertFalse(app.buttons["lock.unlock"].isEnabled)

        app.terminate()
        let relaunched = launch(reset: false)
        XCTAssertTrue(relaunched.staticTexts["lock.lockout"].waitForExistence(timeout: 5))
    }

    // MARK: - Notes

    @MainActor
    func testNoteStaysHiddenUntilRevealedAndSurvivesLock() {
        let app = launchUnlocked()
        addNote(title: "Wallet", content: "apfel birne kirsche", in: app)

        app.collectionViews.staticTexts["Wallet"].tap()
        XCTAssertFalse(app.staticTexts["apfel birne kirsche"].exists)
        tapAndConfirmWithFaceID(app.buttons["Anzeigen"])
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

        tapAndConfirmWithFaceID(app.buttons["note.edit"])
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
        app.buttons["list.add"].tap()
        app.buttons["list.addNote"].tap()
        type("Wallet", into: app.textFields["note.title"])

        XCTAssertFalse(app.buttons["note.save"].isEnabled)
    }

    // MARK: - Helpers

    /// For actions the app guards with device authentication, which the simulator always asks for.
    @MainActor
    private func tapAndConfirmWithFaceID(_ element: XCUIElement) {
        SimulatorBiometrics.enroll()
        element.tap()
        allowFaceIDIfAsked()
        sleep(2)
        SimulatorBiometrics.matchFace()
    }

    @MainActor
    private func addNote(title: String, content: String, in app: XCUIApplication) {
        app.buttons["list.add"].tap()
        app.buttons["list.addNote"].tap()
        type(title, into: app.textFields["note.title"])
        let editor = app.textViews["note.content"]
        editor.tap()
        editor.typeText(content)
        app.buttons["note.save"].tap()
        XCTAssertTrue(app.collectionViews.staticTexts[title].waitForExistence(timeout: 5))
    }

    @MainActor
    private func launch(reset: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        if reset {
            app.launchArguments.append("--reset")
        }
        app.launch()
        return app
    }

    @MainActor
    private func launchUnlocked() -> XCUIApplication {
        let app = launch(reset: true)
        setUpPassword(in: app)
        XCTAssertTrue(app.buttons["list.add"].waitForExistence(timeout: 5))
        return app
    }

    @MainActor
    private func setUpPassword(in app: XCUIApplication) {
        type(password, into: app.secureTextFields["setup.password"])
        type(password, into: app.secureTextFields["setup.confirm"])
        app.buttons["setup.save"].tap()
    }

    @MainActor
    private func unlock(_ app: XCUIApplication) {
        type(password, into: app.secureTextFields["lock.password"])
        app.buttons["lock.unlock"].tap()
    }

    @MainActor
    private func addCard(number: String, in app: XCUIApplication) {
        app.buttons["list.add"].tap()
        app.buttons["list.addCard"].tap()
        type(number, into: app.textFields["card.number"])
        app.buttons["card.save"].tap()
        XCTAssertTrue(cardRow(endingIn: "4242", in: app).waitForExistence(timeout: 5))
    }

    @MainActor
    private func cardRow(endingIn lastFour: String, in app: XCUIApplication) -> XCUIElement {
        app.collectionViews.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "•••• " + lastFour)).firstMatch
    }

    @MainActor
    private func allowFaceIDIfAsked() {
        let permissionAlert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if permissionAlert.waitForExistence(timeout: 3) {
            permissionAlert.buttons.element(boundBy: permissionAlert.buttons.count - 1).tap()
        }
    }

    @MainActor
    private func type(_ text: String, into field: XCUIElement) {
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Missing field \(field)")
        field.tap()
        field.typeText(text)
    }
}
