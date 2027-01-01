import XCTest

final class SetupAndLockUITests: UITestCase {
    @MainActor
    func testSetupRejectsMismatchedPasswords() {
        let app = launch(reset: true)
        app.buttons["setup.new"].tap()
        type("Tisch-4821", into: app.secureTextFields["setup.password"])
        type("Tisch-9999", into: app.secureTextFields["setup.confirm"])
        app.buttons["setup.save"].tap()

        XCTAssertTrue(app.alerts.firstMatch.appears(within: 5))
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
        XCTAssertTrue(strength.appears(within: 5))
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

        XCTAssertTrue(app.buttons["setup.finish"].appears(within: 5))
    }

    @MainActor
    func testWelcomeLeadsToBothWaysOfSettingUp() {
        let app = launch(reset: true)
        app.buttons["setup.otherDevice"].tap()
        XCTAssertTrue(app.staticTexts["guide.searching"].appears(within: 5))
        app.navigationBars.buttons.firstMatch.tap()

        app.buttons["setup.new"].tap()
        XCTAssertTrue(app.secureTextFields["setup.password"].appears(within: 5))
    }

    @MainActor
    func testVaultOfAnotherDeviceIsFoundDuringSetup() {
        let app = launch(reset: true, arguments: ["--other-device-creates-vault", password])
        app.buttons["setup.otherDevice"].tap()

        XCTAssertTrue(app.buttons["setup.foundContinue"].appears(within: 20))
        app.buttons["setup.foundContinue"].tap()
        XCTAssertTrue(app.staticTexts["lock.firstUnlockHint"].appears(within: 5))
        unlock(app)
        XCTAssertTrue(app.buttons["list.add"].appears(within: 5))
    }

    @MainActor
    func testDeviceNameFromSetupIsShownInSettings() {
        // Without animations the button that goes on cannot be tapped for seconds after the name was typed,
        // and the name is not taken then.
        let app = launch(reset: true, animated: true)
        createPassword(in: app)
        let name = app.textFields["setup.deviceName"]
        replaceText(in: name, with: "Mein Testgerät")
        // The offer of iOS to save the password comes up once the name has the keyboard, and takes it away.
        declineToSavePassword(in: app)
        if name.value as? String != "Mein Testgerät" {
            replaceText(in: name, with: "Mein Testgerät")
        }
        expect("Mein Testgerät", in: name)
        finishSetup(in: app)

        tap(app.buttons["list.settings"], until: app.buttons["devices.this"])
        XCTAssertTrue(app.buttons["devices.this"].exists)
        XCTAssertTrue(app.buttons["devices.this"].label.contains("Mein Testgerät"))
    }

    @MainActor
    func testSetupRejectsShortPassword() {
        let app = launch(reset: true)
        app.buttons["setup.new"].tap()
        type("1234567", into: app.secureTextFields["setup.password"])
        type("1234567", into: app.secureTextFields["setup.confirm"])
        app.buttons["setup.save"].tap()

        XCTAssertTrue(app.alerts.firstMatch.appears(within: 5))
        app.alerts.buttons.firstMatch.tap()
        XCTAssertTrue(app.secureTextFields["setup.password"].exists)
        XCTAssertFalse(app.buttons["list.add"].exists)
    }

    @MainActor
    func testSetupUnlocksAndWrongPasswordKeepsAppLocked() {
        let app = launch(reset: true)
        setUpPassword(in: app)
        XCTAssertTrue(app.buttons["list.add"].appears(within: 5))
        app.buttons["list.lock"].tap()

        type("wrong", into: app.secureTextFields["lock.password"])
        app.buttons["lock.unlock"].tap()

        XCTAssertTrue(app.staticTexts["lock.error"].appears(within: 5))
        XCTAssertFalse(app.buttons["list.add"].exists)

        unlock(app)
        XCTAssertTrue(app.buttons["list.add"].appears(within: 5))
    }

    @MainActor
    func testLockButtonLocksApp() {
        let app = launchUnlocked()
        app.buttons["list.lock"].tap()

        XCTAssertTrue(app.secureTextFields["lock.password"].appears(within: 5))
        XCTAssertFalse(app.buttons["list.add"].exists)
    }

    @MainActor
    func testLocksAfterTimeInBackground() {
        let app = launchUnlocked()

        XCUIDevice.shared.press(.home)
        sleep(1)
        app.activate()
        XCTAssertTrue(app.buttons["list.add"].appears(within: 5), "A short absence must not lock the app")

        XCUIDevice.shared.press(.home)
        sleep(8)
        app.activate()
        XCTAssertTrue(app.secureTextFields["lock.password"].appears(within: 5), "The app must be locked after the grace period")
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
        XCTAssertTrue(matchFace(within: 15) { app.buttons["setup.new"].exists })
        setUpPassword(in: app)
        XCTAssertTrue(app.buttons["list.add"].appears(within: 5))
        XCTAssertFalse(cardRow(endingIn: "4242", in: app).exists)
    }

    @MainActor
    func testForgottenPasswordIsReplacedWithTheSheetAndFaceID() {
        SimulatorBiometrics.enroll()
        let app = launchUnlocked()
        addCard(number: "4242424242424242", in: app)
        app.buttons["list.settings"].tap()
        app.buttons["settings.recoverySheet"].tap()
        XCTAssertTrue(matchFace(within: 20) { secretWords(in: app).exists })
        let words = shownWords(in: app)
        XCTAssertEqual(words.count, 24)
        app.buttons["recovery.close"].tap()

        // Whoever is in through Face ID and is asked for the old password finds the way too.
        tap(app.buttons["settings.changePassword"], until: app.buttons["settings.forgotPassword"])
        tap(app.buttons["settings.forgotPassword"], until: app.buttons["forgotten.close"])
        XCTAssertTrue(app.textFields["forgotten.secret.word.0"].exists)
        app.buttons["forgotten.close"].tap()
        XCTAssertTrue(app.buttons["forgotten.close"].disappears(within: 5))
        app.buttons["Abbrechen"].firstMatch.tap()
        app.buttons["settings.close"].tap()

        tap(app.buttons["list.lock"], until: app.buttons["lock.forgotPassword"])
        app.buttons["lock.forgotPassword"].tap()
        app.buttons["Neues Passwort festlegen"].tap()
        typeWords(words.joined(separator: " "), into: "forgotten.secret", in: app)
        waitForWords(24, in: "forgotten.secret", of: app)

        // To look at the sheet the app is left. Coming back, no face may open the app and take the words away.
        XCUIDevice.shared.press(.home)
        sleep(1)
        app.activate()
        sleep(2)
        SimulatorBiometrics.matchFace()
        waitForWords(24, in: "forgotten.secret", of: app)
        scroll(to: app.buttons["forgotten.secret.submit"], in: app)
        tap(app.buttons["forgotten.secret.submit"], until: app.secureTextFields["setup.password"])

        type("Lampe-5678", into: app.secureTextFields["setup.password"])
        type("Lampe-5678", into: app.secureTextFields["setup.confirm"])
        scroll(to: app.buttons["forgotten.replace"], in: app)
        app.buttons["forgotten.replace"].tap()
        XCTAssertTrue(matchFace(within: 20) { app.buttons["forgotten.done"].exists })
        leave(by: app.buttons["forgotten.done"])
        declineToSavePassword(in: app)

        unlock(app)
        XCTAssertTrue(app.staticTexts["lock.error"].appears(within: 5), "The forgotten password no longer opens anything")
        unlock(app, with: "Lampe-5678")
        XCTAssertTrue(cardRow(endingIn: "4242", in: app).appears(within: 5))
    }

    @MainActor
    func testForgotPasswordKeepsCardsWithoutAuthentication() {
        let app = launchUnlocked()
        addCard(number: "4242424242424242", in: app)
        app.buttons["list.lock"].tap()
        SimulatorBiometrics.enroll()

        app.buttons["lock.forgotPassword"].tap()
        app.buttons["Ja, Passwort zurücksetzen"].tap()
        awaitFaceIDPrompt()
        app.terminate()
        SimulatorBiometrics.unenroll()

        let relaunched = launch(reset: false)
        unlock(relaunched)
        XCTAssertTrue(cardRow(endingIn: "4242", in: relaunched).appears(within: 5))
    }

    @MainActor
    func testFaceIDUnlocksAfterPasswordWasUsedOnce() {
        SimulatorBiometrics.enroll()
        let app = launchUnlocked()
        addCard(number: "4242424242424242", in: app)
        app.buttons["list.lock"].tap()

        app.buttons["faceid"].tap()
        awaitFaceIDPrompt()
        // The face is shown later than the five seconds the app waits before it locks while away.
        sleep(3)
        SimulatorBiometrics.matchFace()

        XCTAssertTrue(cardRow(endingIn: "4242", in: app).appears(within: 10))
        let lockField = app.secureTextFields["lock.password"]
        XCTAssertTrue(lockField.disappears(within: 5))
        XCTAssertFalse(lockField.appears(within: 5), "The time under the prompt is no time away")
    }

    @MainActor
    func testFaceIDMismatchKeepsAppLocked() {
        SimulatorBiometrics.enroll()
        let app = launchUnlocked()
        app.buttons["list.lock"].tap()

        app.buttons["faceid"].tap()
        awaitFaceIDPrompt()
        SimulatorBiometrics.rejectFace()
        sleep(3)

        XCTAssertFalse(app.buttons["list.add"].exists)
    }

    @MainActor
    func testFaceIDIsNotOfferedWithoutEnrollment() {
        let app = launchUnlocked()
        app.buttons["list.lock"].tap()

        XCTAssertTrue(app.secureTextFields["lock.password"].appears(within: 5))
        XCTAssertFalse(app.buttons["faceid"].exists)
    }
}
