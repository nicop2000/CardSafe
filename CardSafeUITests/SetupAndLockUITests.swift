import XCTest

final class SetupAndLockUITests: UITestCase {
    @MainActor
    func testSetupRejectsMismatchedPasswords() {
        let app = launch(reset: true)
        app.buttons["setup.new"].tap()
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
        app.buttons["setup.new"].tap()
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
        app.buttons["setup.new"].tap()
        type("12345678", into: app.secureTextFields["setup.password"])
        type("12345678", into: app.secureTextFields["setup.confirm"])
        XCTAssertFalse(app.buttons["setup.save"].isEnabled)

        app.buttons["setup.acceptWeak"].tap()
        app.buttons["setup.save"].tap()

        XCTAssertTrue(app.buttons["setup.finish"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testWelcomeLeadsToBothWaysOfSettingUp() {
        let app = launch(reset: true)
        app.buttons["setup.otherDevice"].tap()
        XCTAssertTrue(app.staticTexts["guide.searching"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()

        app.buttons["setup.new"].tap()
        XCTAssertTrue(app.secureTextFields["setup.password"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testVaultOfAnotherDeviceIsFoundDuringSetup() {
        let app = launch(reset: true, arguments: ["--other-device-creates-vault", password])
        app.buttons["setup.otherDevice"].tap()

        XCTAssertTrue(app.buttons["setup.foundContinue"].waitForExistence(timeout: 20))
        app.buttons["setup.foundContinue"].tap()
        XCTAssertTrue(app.staticTexts["lock.firstUnlockHint"].waitForExistence(timeout: 5))
        unlock(app)
        XCTAssertTrue(app.buttons["list.add"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testDeviceNameFromSetupIsShownInSettings() {
        let app = launch(reset: true)
        createPassword(in: app)
        replaceText(in: app.textFields["setup.deviceName"], with: "Mein Testgerät")
        finishSetup(in: app)

        app.buttons["list.settings"].tap()
        XCTAssertTrue(app.buttons["devices.this"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["devices.this"].label.contains("Mein Testgerät"))
    }

    @MainActor
    func testSetupRejectsShortPassword() {
        let app = launch(reset: true)
        app.buttons["setup.new"].tap()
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

        XCTAssertTrue(app.buttons["setup.new"].waitForExistence(timeout: 10))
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
        // The face was shown later than the app waits before it locks while away.
        XCTAssertFalse(app.secureTextFields["lock.password"].waitForExistence(timeout: 5), "The time under the prompt is no time away")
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
}
