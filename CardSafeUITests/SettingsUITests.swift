import XCTest

final class SettingsUITests: UITestCase {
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
}
