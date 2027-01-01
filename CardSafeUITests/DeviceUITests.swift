import XCTest

final class DeviceUITests: UITestCase {
    @MainActor
    func testRenameThisDevice() {
        let app = launchUnlocked()
        app.buttons["list.settings"].tap()
        app.buttons["devices.this"].tap()
        replaceText(in: app.textFields["device.name"], with: "Schreibtisch\n")
        app.navigationBars.buttons.firstMatch.tap()

        XCTAssertTrue(app.buttons["devices.this"].appears(within: 5))
        XCTAssertTrue(app.buttons["devices.this"].label.contains("Schreibtisch"))
    }

    @MainActor
    func testSettingsExplainHowToAddADevice() {
        let app = launchUnlocked()
        app.buttons["list.settings"].tap()
        app.buttons["devices.add"].tap()

        XCTAssertTrue(app.navigationBars["Gerät hinzufügen"].appears(within: 5))
        XCTAssertTrue(app.staticTexts["Derselbe Apple-Account"].exists)
        XCTAssertFalse(app.images["Erledigt"].exists)
        app.switches["guide.sync"].switches.firstMatch.tap()
        XCTAssertTrue(app.images["Erledigt"].appears(within: 5))
        app.switches["guide.sync"].switches.firstMatch.tap()
        XCTAssertTrue(app.images["Erledigt"].disappears(within: 5))
    }

    @MainActor
    func testAddDeviceHintStaysDismissed() {
        let app = launchUnlocked()
        XCTAssertTrue(app.buttons["home.addDevice"].appears(within: 5))
        app.buttons["home.dismissHint"].tap()
        XCTAssertTrue(app.buttons["home.addDevice"].disappears(within: 5))

        app.terminate()
        let relaunched = launch(reset: false)
        unlock(relaunched)
        XCTAssertTrue(relaunched.buttons["list.add"].appears(within: 5))
        XCTAssertFalse(relaunched.buttons["home.addDevice"].exists)
    }

    @MainActor
    func testExcludedDeviceAsksForThePasswordAndComesBack() {
        launchUnlocked().terminate()
        let app = launch(reset: false, arguments: ["--other-device-excludes-this", password])
        unlock(app)
        XCTAssertTrue(app.staticTexts["lock.excludedHint"].appears(within: 20))
        XCTAssertFalse(app.buttons["list.add"].exists)
        XCTAssertFalse(app.buttons["lock.forgotPassword"].exists, "An excluded device must not be able to delete the entries of the others")

        unlock(app)
        XCTAssertTrue(app.buttons["list.add"].appears(within: 5))
    }

    @MainActor
    func testVaultSetUpAnewElsewhereOpensOnlyAfterConfirming() {
        let app = launchUnlocked(arguments: ["--other-device-replaces-vault", password])
        XCTAssertTrue(app.secureTextFields["lock.password"].appears(within: 30))
        unlock(app)
        XCTAssertTrue(app.staticTexts["lock.differentVaultHint"].appears(within: 10))
        XCTAssertFalse(app.staticTexts["lock.error"].exists)
        XCTAssertFalse(app.buttons["list.add"].exists)

        SimulatorBiometrics.enroll()
        app.buttons["lock.adoptVault"].tap()
        // The dialog moves while the keyboard leaves, and a tap during that misses the button and closes the dialog.
        XCTAssertTrue(app.buttons["Ja, übernehmen"].appears(within: 5))
        sleep(1)
        app.buttons["Ja, übernehmen"].tap()
        XCTAssertTrue(matchFace(within: 15) { !app.staticTexts["lock.differentVaultHint"].exists })
        unlock(app)
        XCTAssertTrue(app.buttons["list.addFirst"].appears(within: 5))
    }

    @MainActor
    func testNewDeviceIsAcknowledged() {
        let app = launchUnlocked(arguments: ["--other-device-joins", password])
        XCTAssertTrue(app.buttons["home.acknowledge"].appears(within: 20))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "iPad von Kim")).firstMatch.exists)
        app.buttons["home.acknowledge"].tap()
        XCTAssertTrue(app.buttons["home.acknowledge"].disappears(within: 5))

        app.buttons["list.settings"].tap()
        XCTAssertTrue(app.buttons["devices.other"].appears(within: 5), "An acknowledged device stays on the list")
    }

    @MainActor
    func testRetiredDeviceIsExcludedInSettings() {
        SimulatorBiometrics.enroll()
        let app = launchUnlocked(arguments: ["--other-device-joins", password])
        XCTAssertTrue(app.buttons["home.acknowledge"].appears(within: 20))
        app.buttons["home.acknowledge"].tap()
        app.buttons["list.settings"].tap()
        app.buttons["devices.other"].tap()
        XCTAssertTrue(app.staticTexts["device.syncNeeded"].appears(within: 5), "Without sync the exclusion would never reach the device")
        XCTAssertFalse(app.buttons["device.exclude"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        turnOnSync(in: app)
        // On a small iPhone the list has moved the row below the bar, where no tap reaches it.
        let row = app.buttons["devices.other"]
        if row.frame.minY < app.navigationBars.firstMatch.frame.maxY {
            app.swipeDown()
        }
        tap(row, until: app.buttons["device.exclude"])
        app.buttons["device.exclude"].tap()
        app.buttons["exclude.mine"].tap()
        app.buttons["exclude.confirm"].tap()
        XCTAssertTrue(matchFace(within: 20) { app.buttons["exclude.done"].exists })
        // The device list refreshes underneath and must not take the page with it.
        sleep(6)
        leave(by: app.buttons["exclude.done"])
        XCTAssertTrue(app.buttons["devices.this"].appears(within: 5))
        XCTAssertFalse(app.buttons["devices.other"].exists)
        app.buttons["settings.close"].tap()
        app.buttons["list.lock"].tap()

        unlock(app)
        XCTAssertTrue(app.buttons["list.add"].appears(within: 5), "The password stays the same")
    }

    @MainActor
    func testUnknownDeviceIsExcludedWithANewPassword() {
        let app = launchUnlocked(arguments: ["--other-device-joins", password])
        XCTAssertTrue(app.buttons["home.unknownDevice"].appears(within: 20))
        addCard(number: "4242424242424242", in: app)
        app.buttons["home.unknownDevice"].tap()
        XCTAssertTrue(app.buttons["exclude.syncNeeded"].appears(within: 5), "Without sync the exclusion would never reach the device")
        XCTAssertFalse(app.secureTextFields["setup.password"].exists)
        app.buttons["exclude.syncNeeded"].tap()
        app.buttons["list.settings"].tap()
        turnOnSync(in: app)
        app.buttons["settings.close"].tap()
        app.buttons["home.unknownDevice"].tap()

        type(password, into: app.secureTextFields["setup.password"])
        type(password + "\n", into: app.secureTextFields["setup.confirm"])
        XCTAssertTrue(app.alerts.firstMatch.appears(within: 5), "The password the other device knows must not be kept")
        app.alerts.buttons.firstMatch.tap()

        replaceText(in: app.secureTextFields["setup.password"], with: "Lampe-5678")
        replaceText(in: app.secureTextFields["setup.confirm"], with: "Lampe-5678")
        app.secureTextFields["setup.confirm"].typeText("\n")
        confirmWithAppPassword(in: app)
        XCTAssertTrue(app.buttons["exclude.done"].appears(within: 15))
        leave(by: app.buttons["exclude.done"])

        XCTAssertTrue(app.buttons["home.unknownDevice"].disappears(within: 5))
        app.buttons["list.settings"].tap()
        XCTAssertTrue(app.buttons["devices.this"].appears(within: 5))
        XCTAssertFalse(app.buttons["devices.other"].exists)
        app.buttons["settings.close"].tap()
        app.buttons["list.lock"].tap()

        unlock(app)
        XCTAssertTrue(app.staticTexts["lock.error"].appears(within: 5), "The old password must no longer work")
        unlock(app, with: "Lampe-5678")
        XCTAssertTrue(cardRow(endingIn: "4242", in: app).appears(within: 5))
    }
}
