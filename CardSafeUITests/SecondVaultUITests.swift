import XCTest

final class SecondVaultUITests: UITestCase {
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
}
