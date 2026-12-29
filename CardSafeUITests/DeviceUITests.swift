import XCTest

final class DeviceUITests: UITestCase {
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

    /// For actions the app guards with device authentication, which the simulator always asks for.
    @MainActor
    private func tapAndConfirmWithFaceID(_ element: XCUIElement) {
        SimulatorBiometrics.enroll()
        element.tap()
        allowFaceIDIfAsked()
        sleep(2)
        SimulatorBiometrics.matchFace()
    }
}
