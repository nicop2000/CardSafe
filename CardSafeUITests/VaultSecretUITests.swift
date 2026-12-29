import XCTest

final class VaultSecretUITests: UITestCase {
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
}
