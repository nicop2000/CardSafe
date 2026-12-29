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
        openNewCard(in: app)

        XCTAssertTrue(app.buttons["card.save"].waitForExistence(timeout: 5))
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

        // With Face ID enrolled, a confirmation would stand in front of the form until a face is shown.
        SimulatorBiometrics.enroll()
        app.buttons["card.edit"].tap()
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
        XCTAssertTrue(show.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(show.count, 2)
        show.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts["4242 4242 4242 4242"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["123"].exists)

        show.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["123"].waitForExistence(timeout: 5), "The CVV needs no confirmation")
        XCTAssertFalse(app.staticTexts["4242 4242 4242 4242"].exists, "Showing one value hides the other")
        XCTAssertEqual(show.count, 1)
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
        scroll(to: app.buttons["settings.deleteAll"], in: app)
        app.buttons["settings.deleteAll"].tap()
        app.buttons["Alles löschen"].tap()
        allowFaceIDIfAsked()
        sleep(2)
        SimulatorBiometrics.matchFace()

        XCTAssertTrue(app.buttons["setup.new"].waitForExistence(timeout: 10))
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

        for attempt in 1...5 {
            type("wrong", into: app.secureTextFields["lock.password"])
            app.buttons["lock.unlock"].tap()
            XCTAssertTrue(app.staticTexts[attempt < 5 ? "lock.error" : "lock.lockout"].waitForExistence(timeout: 5))
        }

        XCTAssertTrue(app.staticTexts["lock.lockout"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.secureTextFields["lock.password"].isEnabled)
        XCTAssertFalse(app.buttons["lock.unlock"].isEnabled)

        app.terminate()
        let relaunched = launch(reset: false)
        XCTAssertTrue(relaunched.staticTexts["lock.lockout"].waitForExistence(timeout: 5))
    }

    // MARK: - Devices

    @MainActor
    func testRenameThisDevice() {
        let app = launchUnlocked()
        app.buttons["list.settings"].tap()
        app.buttons["devices.this"].tap()
        replaceText(in: app.textFields["device.name"], with: "Schreibtisch\n")
        app.navigationBars.buttons.firstMatch.tap()

        XCTAssertTrue(app.buttons["devices.this"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["devices.this"].label.contains("Schreibtisch"))
    }

    @MainActor
    func testSettingsExplainHowToAddADevice() {
        let app = launchUnlocked()
        app.buttons["list.settings"].tap()
        app.buttons["devices.add"].tap()

        XCTAssertTrue(app.navigationBars["Gerät hinzufügen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Derselbe Apple-Account"].exists)
        XCTAssertFalse(app.images["Erledigt"].exists)
        app.switches["guide.sync"].switches.firstMatch.tap()
        XCTAssertTrue(app.images["Erledigt"].waitForExistence(timeout: 5))
        app.switches["guide.sync"].switches.firstMatch.tap()
        XCTAssertTrue(app.images["Erledigt"].waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testAddDeviceHintStaysDismissed() {
        let app = launchUnlocked()
        XCTAssertTrue(app.buttons["home.addDevice"].waitForExistence(timeout: 5))
        app.buttons["home.dismissHint"].tap()
        XCTAssertTrue(app.buttons["home.addDevice"].waitForNonExistence(timeout: 5))

        app.terminate()
        let relaunched = launch(reset: false)
        unlock(relaunched)
        XCTAssertTrue(relaunched.buttons["list.add"].waitForExistence(timeout: 5))
        XCTAssertFalse(relaunched.buttons["home.addDevice"].exists)
    }

    @MainActor
    func testExcludedDeviceAsksForThePasswordAndComesBack() {
        launchUnlocked().terminate()
        let app = launch(reset: false, arguments: ["--other-device-excludes-this", password])
        unlock(app)
        XCTAssertTrue(app.staticTexts["lock.excludedHint"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["list.add"].exists)
        XCTAssertFalse(app.buttons["lock.forgotPassword"].exists, "An excluded device must not be able to delete the entries of the others")

        unlock(app)
        XCTAssertTrue(app.buttons["list.add"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testVaultSetUpAnewElsewhereOpensOnlyAfterConfirming() {
        let app = launchUnlocked(arguments: ["--other-device-replaces-vault", password])
        XCTAssertTrue(app.secureTextFields["lock.password"].waitForExistence(timeout: 30))
        unlock(app)
        XCTAssertTrue(app.staticTexts["lock.differentVaultHint"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["list.add"].exists)

        SimulatorBiometrics.enroll()
        app.buttons["lock.adoptVault"].tap()
        app.buttons["Ja, übernehmen"].tap()
        allowFaceIDIfAsked()
        sleep(2)
        SimulatorBiometrics.matchFace()
        XCTAssertTrue(app.staticTexts["lock.differentVaultHint"].waitForNonExistence(timeout: 10))
        unlock(app)
        XCTAssertTrue(app.buttons["list.addFirst"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testNewDeviceIsAcknowledged() {
        let app = launchUnlocked(arguments: ["--other-device-joins", password])
        XCTAssertTrue(app.buttons["home.acknowledge"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "iPad von Kim")).firstMatch.exists)
        app.buttons["home.acknowledge"].tap()
        XCTAssertTrue(app.buttons["home.acknowledge"].waitForNonExistence(timeout: 5))

        app.buttons["list.settings"].tap()
        XCTAssertTrue(app.buttons["devices.other"].waitForExistence(timeout: 5), "An acknowledged device stays on the list")
    }

    @MainActor
    func testRetiredDeviceIsExcludedInSettings() {
        let app = launchUnlocked(arguments: ["--other-device-joins", password])
        XCTAssertTrue(app.buttons["home.acknowledge"].waitForExistence(timeout: 20))
        app.buttons["home.acknowledge"].tap()
        app.buttons["list.settings"].tap()
        app.buttons["devices.other"].tap()
        XCTAssertTrue(app.staticTexts["device.syncNeeded"].waitForExistence(timeout: 5), "Without sync the exclusion would never reach the device")
        XCTAssertFalse(app.buttons["device.exclude"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        turnOnSync(in: app)
        app.buttons["devices.other"].tap()
        app.buttons["device.exclude"].tap()
        app.buttons["exclude.mine"].tap()
        tapAndConfirmWithFaceID(app.buttons["exclude.confirm"])

        XCTAssertTrue(app.buttons["exclude.done"].waitForExistence(timeout: 15))
        // The device list refreshes underneath and must not take the page with it.
        sleep(6)
        app.buttons["exclude.done"].tap()
        XCTAssertTrue(app.buttons["devices.this"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["devices.other"].exists)
        app.buttons["settings.close"].tap()
        app.buttons["list.lock"].tap()

        unlock(app)
        XCTAssertTrue(app.buttons["list.add"].waitForExistence(timeout: 5), "The password stays the same")
    }

    @MainActor
    func testUnknownDeviceIsExcludedWithANewPassword() {
        let app = launchUnlocked(arguments: ["--other-device-joins", password])
        XCTAssertTrue(app.buttons["home.unknownDevice"].waitForExistence(timeout: 20))
        addCard(number: "4242424242424242", in: app)
        app.buttons["home.unknownDevice"].tap()
        XCTAssertTrue(app.buttons["exclude.syncNeeded"].waitForExistence(timeout: 5), "Without sync the exclusion would never reach the device")
        XCTAssertFalse(app.secureTextFields["setup.password"].exists)
        app.buttons["exclude.syncNeeded"].tap()
        app.buttons["list.settings"].tap()
        turnOnSync(in: app)
        app.buttons["settings.close"].tap()
        app.buttons["home.unknownDevice"].tap()

        type(password, into: app.secureTextFields["setup.password"])
        type(password + "\n", into: app.secureTextFields["setup.confirm"])
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5), "The password the other device knows must not be kept")
        app.alerts.buttons.firstMatch.tap()

        replaceText(in: app.secureTextFields["setup.password"], with: "Lampe-5678")
        replaceText(in: app.secureTextFields["setup.confirm"], with: "Lampe-5678")
        SimulatorBiometrics.enroll()
        app.secureTextFields["setup.confirm"].typeText("\n")
        allowFaceIDIfAsked()
        sleep(2)
        SimulatorBiometrics.matchFace()
        XCTAssertTrue(app.buttons["exclude.done"].waitForExistence(timeout: 15))
        app.buttons["exclude.done"].tap()

        XCTAssertTrue(app.buttons["home.unknownDevice"].waitForNonExistence(timeout: 5))
        app.buttons["list.settings"].tap()
        XCTAssertTrue(app.buttons["devices.this"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["devices.other"].exists)
        app.buttons["settings.close"].tap()
        app.buttons["list.lock"].tap()

        unlock(app)
        XCTAssertTrue(app.staticTexts["lock.error"].waitForExistence(timeout: 5), "The old password must no longer work")
        unlock(app, with: "Lampe-5678")
        XCTAssertTrue(cardRow(endingIn: "4242", in: app).waitForExistence(timeout: 5))
    }

    // MARK: - Notes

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
    func testDeviceWithoutPasscodeAsksForTheAppPassword() {
        let app = launchUnlocked(arguments: ["--device-has-no-passcode"])
        app.buttons["list.settings"].tap()

        app.buttons["settings.recoverySheet"].tap()
        let field = app.alerts.secureTextFields["confirm.password"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("falsch-9999")
        app.alerts.buttons["OK"].tap()
        XCTAssertTrue(app.alerts.staticTexts["Falsches Passwort. Bitte versuche es erneut."].waitForExistence(timeout: 5))
        XCTAssertFalse(secretWords(in: app).exists)

        app.alerts.secureTextFields["confirm.password"].typeText(password)
        app.alerts.buttons["OK"].tap()
        XCTAssertTrue(secretWords(in: app).waitForExistence(timeout: 5))
    }

    // MARK: - The vault's secret

    @MainActor
    func testDeviceWithoutTheSecretAsksForItsWordsBeforeThePassword() {
        let app = launch(reset: true, arguments: ["--device-has-no-passcode"], sheetIsKept: false)
        createPassword(in: app)
        app.buttons["setup.finish"].tap()
        XCTAssertTrue(app.buttons["setup.recovery.show"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["setup.recovery.skip"].exists, "The sheet cannot be skipped")
        XCTAssertFalse(app.buttons["setup.recovery.done"].exists)
        app.buttons["setup.recovery.show"].tap()
        confirmWithAppPassword(in: app)
        let words = shownWords(in: app)
        XCTAssertEqual(words.count, 24)
        XCTAssertTrue(app.buttons["recovery.share"].exists)

        scroll(to: app.buttons["recovery.check"], in: app)
        app.buttons["recovery.check"].tap()
        XCTAssertFalse(app.staticTexts[words[0]].exists, "The words must not be on screen while they are asked for")
        let asked = (0..<3).map { index -> String in
            let label = app.staticTexts["recovery.check.position.\(index)"]
            XCTAssertTrue(label.waitForExistence(timeout: 5))
            return words[Int(label.label.filter(\.isNumber))! - 1]
        }
        type(asked[0], into: app.textFields["recovery.check.word.0"])
        type(asked[1], into: app.textFields["recovery.check.word.1"])
        type("falsch", into: app.textFields["recovery.check.word.2"])
        app.buttons["recovery.check.submit"].tap()
        XCTAssertTrue(app.staticTexts["recovery.check.error"].waitForExistence(timeout: 5))
        replaceText(in: app.textFields["recovery.check.word.2"], with: asked[2])
        app.buttons["recovery.check.submit"].tap()

        XCTAssertTrue(app.buttons["recovery.continue"].waitForExistence(timeout: 5), "A page says that the sheet is kept")
        XCTAssertTrue(app.staticTexts["Bogen gesichert"].exists)
        XCTAssertTrue(text(containing: "Ohne den Bogen und ohne ein anderes Gerät", in: app).exists)
        XCTAssertFalse(app.buttons["list.add"].exists, "The entries come after it, not at once")
        keepScreenshot(named: "Confirmation after the check")
        app.buttons["recovery.continue"].tap()
        XCTAssertTrue(app.buttons["list.add"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["home.recoverySheet"].exists)
        addCard(number: "4242424242424242", in: app)
        app.terminate()

        let newDevice = launch(reset: false, arguments: ["--device-lacks-secret"], sheetIsKept: false)
        XCTAssertTrue(newDevice.staticTexts["lock.secretHint"].waitForExistence(timeout: 5))
        XCTAssertFalse(newDevice.secureTextFields["lock.password"].exists)
        let other = words[23] == "zoo" ? "abandon" : "zoo"
        // The first four letters are enough: the app writes the word out. The return key and the space both move on.
        typeWords(String(words[0].prefix(4)) + "\n" + words.dropFirst().dropLast().map { $0.prefix(4) + " " }.joined() + other,
                  into: "lock.secret", in: newDevice)
        waitForWords(24, in: "lock.secret", of: newDevice)
        XCTAssertEqual(newDevice.textFields["lock.secret.word.0"].value as? String, words[0])
        XCTAssertEqual(newDevice.textFields["lock.secret.word.22"].value as? String, words[22])
        // The page has followed the cursor down to the last field.
        let lastField = newDevice.textFields["lock.secret.word.23"]
        XCTAssertLessThan(lastField.frame.maxY, newDevice.keyboards.firstMatch.frame.minY)
        XCTAssertTrue(lastField.isHittable)
        keepScreenshot(named: "All words typed")
        newDevice.buttons["lock.secret.submit"].tap()
        XCTAssertTrue(newDevice.staticTexts["lock.secret.error"].waitForExistence(timeout: 5))
        XCTAssertFalse(newDevice.secureTextFields["lock.password"].exists)

        // The last field still has the keyboard and its word, so the wrong word is corrected without tapping it again.
        // On the last field the return key hands the words in.
        let last = newDevice.textFields["lock.secret.word.23"]
        XCTAssertEqual(last.value as? String, other)
        last.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: other.count) + words[23] + "\n")
        XCTAssertTrue(newDevice.secureTextFields["lock.password"].waitForExistence(timeout: 5))
        unlock(newDevice)
        XCTAssertTrue(cardRow(endingIn: "4242", in: newDevice).waitForExistence(timeout: 5))
        XCTAssertFalse(newDevice.buttons["setup.recovery.show"].exists, "A device that was given the words is not asked for the sheet")
        XCTAssertFalse(newDevice.buttons["home.recoverySheet"].exists)
    }

    @MainActor
    func testQuittingBeforeTheSheetIsKeptLeadsBackToIt() {
        let app = launch(reset: true, arguments: ["--device-has-no-passcode"], sheetIsKept: false)
        createPassword(in: app)
        app.buttons["setup.finish"].tap()
        XCTAssertTrue(app.buttons["setup.recovery.show"].waitForExistence(timeout: 5))
        app.terminate()

        let relaunched = launch(reset: false, arguments: ["--device-has-no-passcode"], sheetIsKept: false)
        unlock(relaunched)
        XCTAssertTrue(relaunched.buttons["setup.recovery.show"].waitForExistence(timeout: 5))
        XCTAssertFalse(relaunched.buttons["list.add"].exists, "The entries stay out of reach until the sheet is kept")
        XCTAssertFalse(relaunched.buttons["setup.recovery.skip"].exists)

        relaunched.buttons["setup.recovery.show"].tap()
        confirmWithAppPassword(in: relaunched)
        passRecoveryCheck(in: relaunched)
        XCTAssertTrue(relaunched.buttons["list.add"].waitForExistence(timeout: 5))
        relaunched.terminate()

        let afterwards = launch(reset: false, arguments: ["--device-has-no-passcode"], sheetIsKept: false)
        unlock(afterwards)
        XCTAssertTrue(afterwards.buttons["list.add"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSecretIsShownInGuideAndSettingsOnlyAfterConfirmation() {
        let app = launchUnlocked(arguments: ["--device-has-no-passcode"])
        XCTAssertFalse(app.buttons["home.recoverySheet"].exists, "A sheet that is kept needs no reminder")
        app.buttons["list.settings"].tap()
        app.buttons["settings.recoverySheet"].tap()
        XCTAssertTrue(app.alerts.buttons["Abbrechen"].waitForExistence(timeout: 5))
        app.alerts.buttons["Abbrechen"].tap()
        XCTAssertFalse(app.otherElements["secret.words"].exists)

        app.buttons["settings.recoverySheet"].tap()
        confirmWithAppPassword(in: app)
        let words = shownWords(in: app)
        app.buttons["recovery.close"].tap()

        app.buttons["devices.add"].tap()
        XCTAssertFalse(secretWords(in: app).exists)
        scroll(to: app.buttons["guide.showSecret"], in: app)
        app.buttons["guide.showSecret"].tap()
        confirmWithAppPassword(in: app)
        XCTAssertEqual(shownWords(in: app), words)
    }

    @MainActor
    func testExcludingAnUnknownDeviceNamesTheDevicesThatStayAndAsksForANewSheet() {
        let app = launchUnlocked(arguments: ["--two-other-devices-join", password, "--device-has-no-passcode"])
        XCTAssertTrue(app.buttons["home.acknowledge"].waitForExistence(timeout: 20))
        let confirmed = app.descendants(matching: .any).matching(identifier: "home.newDevice").firstMatch.label.contains("Mac von Kim") ? "Mac von Kim" : "iPad von Kim"
        app.buttons["home.acknowledge"].tap()
        XCTAssertTrue(app.buttons["home.unknownDevice"].waitForExistence(timeout: 5))
        app.buttons["list.settings"].tap()
        turnOnSync(in: app)
        app.buttons["settings.close"].tap()
        app.buttons["home.unknownDevice"].tap()

        let keepingAccess = app.descendants(matching: .any).matching(identifier: "exclude.keepingAccess").firstMatch
        XCTAssertTrue(keepingAccess.waitForExistence(timeout: 5))
        XCTAssertTrue(keepingAccess.label.contains(confirmed), "The device that was confirmed gets the new vault key without the words")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "exclude.needingWords").firstMatch.exists)
        scroll(to: app.secureTextFields["setup.confirm"], in: app)
        type("Lampe-5678", into: app.secureTextFields["setup.password"])
        type("Lampe-5678\n", into: app.secureTextFields["setup.confirm"])
        confirmWithAppPassword(in: app)
        XCTAssertTrue(app.buttons["exclude.done"].waitForExistence(timeout: 15))
        let newSheet = app.staticTexts.matching(identifier: "exclude.nextSteps").containing(NSPredicate(format: "label CONTAINS %@", "Sichere den Wiederherstellungsbogen neu")).firstMatch
        XCTAssertTrue(newSheet.exists, "The old sheet no longer works, and the page says so")
        app.buttons["exclude.done"].tap()

        XCTAssertTrue(app.staticTexts["home.recoverySheet.outdated"].waitForExistence(timeout: 5), "The old sheet no longer works")
        app.buttons["home.recoverySheet"].tap()
        confirmWithAppPassword(in: app, password: "Lampe-5678")
        passRecoveryCheck(in: app)
        XCTAssertTrue(app.buttons["home.recoverySheet"].waitForNonExistence(timeout: 5))
        app.buttons["list.settings"].tap()
        app.buttons["settings.recoverySheet"].tap()
        confirmWithAppPassword(in: app, password: "Lampe-5678")
        XCTAssertTrue(app.staticTexts["recovery.kept"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["recovery.check"].exists)
    }

    @MainActor
    func testDeviceThatWasNotConfirmedIsNamedAsNeedingTheWords() {
        let app = launchUnlocked(arguments: ["--two-other-devices-join", password])
        XCTAssertTrue(app.buttons["home.unknownDevice"].waitForExistence(timeout: 20))
        app.buttons["list.settings"].tap()
        turnOnSync(in: app)
        app.buttons["settings.close"].tap()
        app.buttons["home.unknownDevice"].tap()

        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "exclude.needingWords").firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "exclude.keepingAccess").firstMatch.exists)
    }

    @MainActor
    private func secretWords(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "secret.words").firstMatch
    }

    /// The 24 words as the app shows them, read off the screen like a person would.
    @MainActor
    private func shownWords(in app: XCUIApplication) -> [String] {
        let shown = secretWords(in: app)
        XCTAssertTrue(shown.waitForExistence(timeout: 5))
        return shown.label.split(separator: " ").map(String.init).filter { $0.allSatisfy(\.isLetter) }
    }

    @MainActor
    private func scroll(to element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<4 where !(element.exists && element.isHittable) {
            app.swipeUp()
        }
    }

    // MARK: - A second vault

    @MainActor
    func testSecondVaultIsExplainedAndJoined() {
        let otherPassword = "Stuhl-7350"
        let app = launchUnlocked(arguments: ["--other-device-sets-up-separately", otherPassword])
        addCard(number: "4242424242424242", in: app)
        let otherCard = app.collectionViews.staticTexts["Main Card"]
        XCTAssertTrue(app.buttons["home.separateVault.open"].waitForExistence(timeout: 20))
        XCTAssertFalse(otherCard.exists, "The other vault's entries cannot be read yet")

        app.buttons["home.separateVault.open"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "join.meaning").firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(text(containing: "dann gib nichts ein", in: app).exists, "The warning stands on the first panel")
        scroll(to: app.buttons["join.start"], in: app)
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "join.remaining").firstMatch.exists)
        XCTAssertTrue(text(containing: "Es bleibt das CardSafe von diesem Gerät", in: app).exists)
        XCTAssertTrue(text(containing: "Passwort und Wiederherstellungsbogen von diesem Gerät gelten weiter", in: app).exists)
        XCTAssertTrue(text(containing: "Zurücksetzen löscht alles", in: app).exists)
        app.buttons["join.start"].tap()

        typeWords(String(repeating: "aban ", count: 23) + "zoo", into: "join.secret", in: app)
        waitForWords(24, in: "join.secret", of: app)
        app.buttons["join.secret.submit"].tap()
        XCTAssertTrue(app.staticTexts["join.secret.error"].waitForExistence(timeout: 5))
        app.textFields["join.secret.word.23"].typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + "art")
        app.buttons["join.secret.submit"].tap()

        XCTAssertTrue(app.staticTexts["join.attempts"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["join.attempts"].label.hasSuffix("5"))
        type(password + "\n", into: app.secureTextFields["join.password"])
        XCTAssertTrue(app.staticTexts["join.error"].waitForExistence(timeout: 10), "This vault's password is not the other one's")
        XCTAssertTrue(app.staticTexts["join.attempts"].label.hasSuffix("4"), "The wrong one was counted, and the page says so")
        XCTAssertFalse(app.buttons["join.done"].exists)
        type(otherPassword + "\n", into: app.secureTextFields["join.password"])

        XCTAssertTrue(app.buttons["join.done"].waitForExistence(timeout: 15))
        XCTAssertTrue(text(containing: "Geblieben ist das CardSafe von diesem Gerät", in: app).exists)
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "join.nextSteps").firstMatch.exists)
        scroll(to: app.buttons["join.done"], in: app)
        XCTAssertTrue(text(containing: "Setze keines der Geräte zurück", in: app).exists)
        app.buttons["join.done"].tap()
        XCTAssertTrue(otherCard.waitForExistence(timeout: 5))
        XCTAssertTrue(cardRow(endingIn: "4242", in: app).exists)

        // The other vault's device is not taken as known. It is shown as one that came with the join.
        let joined = app.descendants(matching: .any).matching(identifier: "home.joinedDevice").firstMatch
        XCTAssertTrue(joined.waitForExistence(timeout: 10))
        XCTAssertTrue(joined.label.contains("iPad von Kim"))
        app.buttons["home.acknowledge"].tap()
        XCTAssertTrue(app.staticTexts["home.status"].waitForExistence(timeout: 5))
        // The next look at the keychain must bring neither notice back.
        sleep(6)
        XCTAssertFalse(app.buttons["home.separateVault.open"].exists)
        XCTAssertFalse(app.buttons["home.acknowledge"].exists)
        XCTAssertTrue(app.staticTexts["home.status"].exists)
    }

    @MainActor
    func testSecondVaultThatRemainsTakesThisDeviceIn() {
        let otherPassword = "Stuhl-7350"
        let app = launchUnlocked(arguments: ["--other-device-sets-up-separately", otherPassword, "--other-vault-remains"])
        addCard(number: "4242424242424242", in: app)
        let otherCard = app.collectionViews.staticTexts["Main Card"]
        XCTAssertTrue(app.buttons["home.separateVault.open"].waitForExistence(timeout: 20))

        app.buttons["home.separateVault.open"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "join.meaning").firstMatch.waitForExistence(timeout: 5))
        scroll(to: app.buttons["join.start"], in: app)
        XCTAssertTrue(text(containing: "Es bleibt das CardSafe vom anderen Gerät", in: app).exists)
        XCTAssertTrue(text(containing: "Danach entsperrst du es mit dem Passwort des anderen CardSafe", in: app).exists)
        app.buttons["join.start"].tap()
        typeWords(String(repeating: "aban ", count: 23) + "art", into: "join.secret", in: app)
        waitForWords(24, in: "join.secret", of: app)
        app.buttons["join.secret.submit"].tap()
        type(otherPassword + "\n", into: app.secureTextFields["join.password"])

        XCTAssertTrue(app.buttons["join.done"].waitForExistence(timeout: 15))
        XCTAssertTrue(text(containing: "Geblieben ist das CardSafe vom anderen Gerät", in: app).exists)
        XCTAssertTrue(text(containing: "Dieses Gerät entsperrst du ab jetzt mit dem Passwort des anderen CardSafe", in: app).exists)
        scroll(to: app.buttons["join.done"], in: app)
        app.buttons["join.done"].tap()
        XCTAssertTrue(otherCard.waitForExistence(timeout: 5))
        XCTAssertTrue(cardRow(endingIn: "4242", in: app).exists, "Its own entries came along")
        let joined = app.descendants(matching: .any).matching(identifier: "home.joinedDevice").firstMatch
        XCTAssertTrue(joined.waitForExistence(timeout: 10))
        app.buttons["home.acknowledge"].tap()
        XCTAssertTrue(app.staticTexts["home.status"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["home.separateVault.open"].exists)

        app.buttons["list.lock"].tap()
        unlock(app)
        XCTAssertTrue(app.staticTexts["lock.error"].waitForExistence(timeout: 10), "The password this device had opens nothing any more")
        unlock(app, with: otherPassword)
        XCTAssertTrue(app.buttons["list.add"].waitForExistence(timeout: 10))
        XCTAssertTrue(otherCard.waitForExistence(timeout: 5))
        XCTAssertTrue(cardRow(endingIn: "4242", in: app).exists)
    }

    @MainActor
    func testSecondVaultNobodyKnowsIsHiddenAndStaysHidden() {
        let arguments = ["--other-device-sets-up-separately", "Stuhl-7350"]
        let app = launchUnlocked(arguments: arguments)
        let notice = app.buttons["home.separateVault.open"]
        XCTAssertTrue(notice.waitForExistence(timeout: 20))
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "home.separateVault").firstMatch.label.contains("das dieses Gerät nicht lesen kann"))
        notice.tap()
        scroll(to: app.buttons["join.unknown"], in: app)
        app.buttons["join.unknown"].tap()

        XCTAssertTrue(notice.waitForNonExistence(timeout: 5))
        sleep(6)
        XCTAssertFalse(notice.exists)
        app.buttons["list.settings"].tap()
        scroll(to: app.buttons["settings.deleteAll"], in: app)
        app.buttons["settings.deleteAll"].tap()
        XCTAssertTrue(text(containing: "ein zweites CardSafe", in: app).waitForExistence(timeout: 5),
                      "A reset deletes the hidden vault as well, and says so")
        app.terminate()

        let relaunched = launch(reset: false, arguments: arguments)
        unlock(relaunched)
        XCTAssertTrue(relaunched.buttons["list.add"].waitForExistence(timeout: 5))
        sleep(6)
        XCTAssertFalse(relaunched.buttons["home.separateVault.open"].exists)
    }

    @MainActor
    func testDeviceWhoseVaultWasTakenOverAsksForTheOtherKeyAndPassword() {
        let otherPassword = "Stuhl-7350"
        let first = launchUnlocked()
        addCard(number: "4242424242424242", in: first)
        first.terminate()

        let app = launch(reset: false, arguments: ["--other-device-takes-this-vault-over", otherPassword, password])
        unlock(app)
        XCTAssertTrue(app.staticTexts["lock.secretOfJoinedVaultHint"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["lock.secretOfJoinedVaultHint"].label.contains("Setze dieses Gerät nicht zurück"))
        XCTAssertFalse(app.buttons["list.add"].exists)
        XCTAssertFalse(app.secureTextFields["lock.password"].exists, "The other vault's key comes before its password")
        typeWords(String(repeating: "aban ", count: 23) + "art", into: "lock.secret", in: app)
        waitForWords(24, in: "lock.secret", of: app)
        app.buttons["lock.secret.submit"].tap()

        XCTAssertTrue(app.staticTexts["lock.joinedElsewhereHint"].waitForExistence(timeout: 5))
        unlock(app)
        XCTAssertTrue(app.staticTexts["lock.error"].waitForExistence(timeout: 10), "This device's old password opens nothing any more")
        unlock(app, with: otherPassword)
        XCTAssertTrue(app.buttons["list.add"].waitForExistence(timeout: 10))
        XCTAssertTrue(cardRow(endingIn: "4242", in: app).waitForExistence(timeout: 5), "Its own entries came along")
        XCTAssertTrue(app.collectionViews.staticTexts["Main Card"].exists)
        XCTAssertFalse(app.buttons["home.separateVault.open"].exists)
    }

    @MainActor
    func testResetOnADeviceWhoseVaultWasTakenOverSaysWhatItDeletes() {
        let first = launchUnlocked()
        first.terminate()

        let app = launch(reset: false, arguments: ["--other-device-takes-this-vault-over", "Stuhl-7350", password])
        unlock(app)
        XCTAssertTrue(app.staticTexts["lock.secretOfJoinedVaultHint"].waitForExistence(timeout: 30))
        scroll(to: app.buttons["lock.forgotPassword"], in: app)
        app.buttons["lock.forgotPassword"].tap()

        XCTAssertTrue(text(containing: "Zurücksetzen löscht hier das gemeinsame CardSafe", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(text(containing: "Tresorschlüssel und dem Passwort des anderen CardSafe", in: app).exists)
    }

    @MainActor
    private func text(containing part: String, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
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

    // MARK: - Word fields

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

    // MARK: - Leaving the app with a sheet open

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

    // MARK: - Helpers

    // MARK: - Apple Watch

    @MainActor
    func testWatchStaysOffUntilTheExplanationWasShownAndThePasswordEntered() {
        // A simulator cannot pair a watch, so the app is given one that lives in its own process.
        let app = launchUnlocked(arguments: ["--watch-in-reach"])
        app.buttons["list.settings"].tap()
        let toggle = app.switches["settings.watch"]
        scroll(to: toggle, in: app)
        XCTAssertEqual(toggle.value as? String, "0", "The watch is off until the user switches it on")

        toggle.switches.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Was die freigegebenen Einträge schützt"].waitForExistence(timeout: 5))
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
    private func turnOnSync(in app: XCUIApplication) {
        let toggle = app.switches["settings.sync"]
        if !toggle.waitForExistence(timeout: 3) {
            app.swipeUp()
        }
        toggle.switches.firstMatch.tap()
    }

    @MainActor
    private func openNewCard(in app: XCUIApplication) {
        open("list.addCard", in: app, until: app.textFields["card.number"])
    }

    @MainActor
    private func openNewNote(in app: XCUIApplication) {
        open("list.addNote", in: app, until: app.textFields["note.title"])
    }

    /// On a busy simulator a tap on an entry of the menu is now and then dropped and the menu stays open.
    /// So the tap is repeated while the menu stands and the form has not come.
    @MainActor
    private func open(_ item: String, in app: XCUIApplication, until form: XCUIElement) {
        app.buttons["list.add"].tap()
        let entry = app.buttons[item]
        var taps = 0
        while taps < 3, !form.exists, entry.waitForExistence(timeout: 5) {
            entry.tap()
            taps += 1
            _ = form.waitForExistence(timeout: 3)
        }
    }

    @MainActor
    private func addNote(title: String, content: String, in app: XCUIApplication) {
        openNewNote(in: app)
        type(title, into: app.textFields["note.title"])
        let editor = app.textViews["note.content"]
        editor.tap()
        editor.typeText(content)
        app.buttons["note.save"].tap()
        XCTAssertTrue(app.collectionViews.staticTexts[title].waitForExistence(timeout: 5))
    }

    @MainActor
    /// Unless a test is about the recovery sheet itself, the app takes it as kept: the setup does not end
    /// before 24 words were copied off the screen and three of them typed in again.
    private func launch(reset: Bool, arguments: [String] = [], sheetIsKept: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"] + arguments
        if sheetIsKept {
            app.launchArguments.append("--recovery-sheet-kept")
        }
        if reset {
            app.launchArguments.append("--reset")
        }
        app.launch()
        return app
    }

    @MainActor
    private func launchUnlocked(arguments: [String] = []) -> XCUIApplication {
        let app = launch(reset: true, arguments: arguments)
        setUpPassword(in: app)
        XCTAssertTrue(app.buttons["list.add"].waitForExistence(timeout: 5))
        return app
    }

    @MainActor
    private func setUpPassword(in app: XCUIApplication) {
        createPassword(in: app)
        finishSetup(in: app)
    }

    /// Leaves the closing page of the setup. The recovery sheet is taken as kept, so nothing follows it.
    @MainActor
    private func finishSetup(in app: XCUIApplication) {
        app.buttons["setup.finish"].tap()
    }

    @MainActor
    private func confirmWithAppPassword(in app: XCUIApplication, password: String = "Tisch-4821") {
        let field = app.alerts.secureTextFields["confirm.password"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(password)
        app.alerts.buttons["OK"].tap()
        // Above a keyboard the alert moves up once its field has the focus, and a tap during that move misses the button.
        let stillFilled = NSPredicate { _, _ in field.exists && (field.value as? String)?.contains("•") == true }
        if XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: stillFilled, object: nil)], timeout: 2) == .completed {
            app.alerts.buttons["OK"].tap()
        }
    }

    /// Opens the check from the recovery sheet that is on screen and names the three words it asks for.
    @MainActor
    private func passRecoveryCheck(in app: XCUIApplication) {
        let words = shownWords(in: app)
        scroll(to: app.buttons["recovery.check"], in: app)
        app.buttons["recovery.check"].tap()
        for index in 0..<3 {
            let label = app.staticTexts["recovery.check.position.\(index)"]
            XCTAssertTrue(label.waitForExistence(timeout: 5))
            type(words[Int(label.label.filter(\.isNumber))! - 1], into: app.textFields["recovery.check.word.\(index)"])
        }
        app.buttons["recovery.check.submit"].tap()
        XCTAssertTrue(app.buttons["recovery.continue"].waitForExistence(timeout: 5))
        app.buttons["recovery.continue"].tap()
    }

    @MainActor
    private func createPassword(in app: XCUIApplication) {
        app.buttons["setup.new"].tap()
        type(password, into: app.secureTextFields["setup.password"])
        type(password, into: app.secureTextFields["setup.confirm"])
        app.buttons["setup.save"].tap()
        XCTAssertTrue(app.buttons["setup.finish"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func replaceText(in field: XCUIElement, with text: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Missing field \(field)")
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 30) + text)
    }

    /// Types into the numbered word fields, beginning with the first. A space or a line break in `text` moves
    /// on to the next field, as it does for the user.
    @MainActor
    private func typeWords(_ text: String, into identifier: String, in app: XCUIApplication) {
        type(text, into: app.textFields["\(identifier).word.0"])
    }

    /// The keys are sent faster than the app takes them, so what a field ends up showing is waited for.
    @MainActor
    private func expect(_ expected: String, as attribute: String = "value", in element: XCUIElement,
                        _ message: String = "", line: UInt = #line) {
        let reached = XCTNSPredicateExpectation(predicate: NSPredicate(format: "%K == %@", attribute, expected), object: element)
        if XCTWaiter.wait(for: [reached], timeout: 10) != .completed {
            let shown = attribute == "label" ? element.label : element.value as? String
            XCTAssertEqual(shown, expected, message, line: line)
        }
    }

    /// The keys are sent faster than the app takes them, so the count is waited for.
    @MainActor
    private func waitForWords(_ count: Int, in identifier: String, of app: XCUIApplication) {
        let label = app.staticTexts["\(identifier).count"]
        let reached = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "\(count) von 24 Wörtern"), object: label)
        XCTAssertEqual(XCTWaiter.wait(for: [reached], timeout: 15), .completed, "Got \(label.label)")
    }

    @MainActor
    private func keepScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func unlock(_ app: XCUIApplication, with password: String = "Tisch-4821") {
        type(password, into: app.secureTextFields["lock.password"])
        app.buttons["lock.unlock"].tap()
    }

    @MainActor
    private func addCard(number: String, in app: XCUIApplication) {
        openNewCard(in: app)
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
