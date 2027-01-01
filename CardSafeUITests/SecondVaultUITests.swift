import XCTest

final class SecondVaultUITests: UITestCase {
    @MainActor
    func testSecondVaultIsExplainedAndJoined() {
        let otherPassword = "Stuhl-7350"
        let app = launchUnlocked(arguments: ["--other-device-sets-up-separately", otherPassword])
        addCard(number: "4242424242424242", in: app)
        let otherCard = app.collectionViews.staticTexts["Main Card"]
        XCTAssertTrue(app.buttons["home.separateVault.open"].appears(within: 20))
        XCTAssertFalse(otherCard.exists, "The other vault's entries cannot be read yet")

        app.buttons["home.separateVault.open"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "join.meaning").firstMatch.appears(within: 5))
        XCTAssertTrue(text(containing: "dann gib nichts ein", in: app).exists, "The warning stands on the first panel")
        scroll(to: app.buttons["join.start"], in: app)
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "join.remaining").firstMatch.exists)
        XCTAssertTrue(text(containing: "Es bleibt das Hidden Pocket von diesem Gerät", in: app).exists)
        XCTAssertTrue(text(containing: "Passwort und Wiederherstellungsbogen von diesem Gerät gelten weiter", in: app).exists)
        XCTAssertTrue(text(containing: "Zurücksetzen löscht alles", in: app).exists)
        app.buttons["join.start"].tap()

        typeWords(String(repeating: "aban ", count: 23) + "zoo", into: "join.secret", in: app)
        waitForWords(24, in: "join.secret", of: app)
        tap(app.buttons["join.secret.submit"], until: app.staticTexts["join.secret.error"])
        XCTAssertTrue(app.staticTexts["join.secret.error"].appears(within: 5))
        app.textFields["join.secret.word.23"].typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + "art")
        app.buttons["join.secret.submit"].tap()

        XCTAssertTrue(app.staticTexts["join.attempts"].appears(within: 5))
        XCTAssertTrue(app.staticTexts["join.attempts"].label.hasSuffix("5"))
        type(password + "\n", into: app.secureTextFields["join.password"])
        XCTAssertTrue(app.staticTexts["join.error"].appears(within: 10), "This vault's password is not the other one's")
        XCTAssertTrue(app.staticTexts["join.attempts"].label.hasSuffix("4"), "The wrong one was counted, and the page says so")
        XCTAssertFalse(app.buttons["join.done"].exists)
        type(otherPassword + "\n", into: app.secureTextFields["join.password"])

        XCTAssertTrue(app.buttons["join.done"].appears(within: 15))
        XCTAssertTrue(text(containing: "Geblieben ist das Hidden Pocket von diesem Gerät", in: app).exists)
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "join.nextSteps").firstMatch.exists)
        scroll(to: app.buttons["join.done"], in: app)
        XCTAssertTrue(text(containing: "Setze keines der Geräte zurück", in: app).exists)
        leave(by: app.buttons["join.done"])
        XCTAssertTrue(otherCard.appears(within: 5))
        XCTAssertTrue(cardRow(endingIn: "4242", in: app).exists)

        // The other vault's device is not taken as known. It is shown as one that came with the join.
        let joined = app.descendants(matching: .any).matching(identifier: "home.joinedDevice").firstMatch
        XCTAssertTrue(joined.appears(within: 10))
        XCTAssertTrue(joined.label.contains("iPad von Kim"))
        app.buttons["home.acknowledge"].tap()
        XCTAssertTrue(app.staticTexts["home.status"].appears(within: 5))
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
        XCTAssertTrue(app.buttons["home.separateVault.open"].appears(within: 20))

        app.buttons["home.separateVault.open"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "join.meaning").firstMatch.appears(within: 5))
        scroll(to: app.buttons["join.start"], in: app)
        XCTAssertTrue(text(containing: "Es bleibt das Hidden Pocket vom anderen Gerät", in: app).exists)
        XCTAssertTrue(text(containing: "Danach entsperrst du es mit dem Passwort des anderen Hidden Pocket", in: app).exists)
        app.buttons["join.start"].tap()
        typeWords(String(repeating: "aban ", count: 23) + "art", into: "join.secret", in: app)
        waitForWords(24, in: "join.secret", of: app)
        tap(app.buttons["join.secret.submit"], until: app.secureTextFields["join.password"])
        type(otherPassword + "\n", into: app.secureTextFields["join.password"])

        XCTAssertTrue(app.buttons["join.done"].appears(within: 15))
        XCTAssertTrue(text(containing: "Geblieben ist das Hidden Pocket vom anderen Gerät", in: app).exists)
        XCTAssertTrue(text(containing: "Dieses Gerät entsperrst du ab jetzt mit dem Passwort des anderen Hidden Pocket", in: app).exists)
        scroll(to: app.buttons["join.done"], in: app)
        leave(by: app.buttons["join.done"])
        XCTAssertTrue(otherCard.appears(within: 5))
        XCTAssertTrue(cardRow(endingIn: "4242", in: app).exists, "Its own entries came along")
        let joined = app.descendants(matching: .any).matching(identifier: "home.joinedDevice").firstMatch
        XCTAssertTrue(joined.appears(within: 10))
        app.buttons["home.acknowledge"].tap()
        XCTAssertTrue(app.staticTexts["home.status"].appears(within: 5))
        XCTAssertFalse(app.buttons["home.separateVault.open"].exists)

        app.buttons["list.lock"].tap()
        unlock(app)
        XCTAssertTrue(app.staticTexts["lock.error"].appears(within: 10), "The password this device had opens nothing any more")
        unlock(app, with: otherPassword)
        XCTAssertTrue(app.buttons["list.add"].appears(within: 10))
        XCTAssertTrue(otherCard.appears(within: 5))
        XCTAssertTrue(cardRow(endingIn: "4242", in: app).exists)
    }

    @MainActor
    func testSecondVaultNobodyKnowsIsHiddenAndStaysHidden() {
        let arguments = ["--other-device-sets-up-separately", "Stuhl-7350"]
        let app = launchUnlocked(arguments: arguments)
        let notice = app.buttons["home.separateVault.open"]
        XCTAssertTrue(notice.appears(within: 20))
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "home.separateVault").firstMatch.label.contains("das dieses Gerät nicht lesen kann"))
        notice.tap()
        scroll(to: app.buttons["join.unknown"], in: app)
        app.buttons["join.unknown"].tap()

        XCTAssertTrue(notice.disappears(within: 5))
        sleep(6)
        XCTAssertFalse(notice.exists)
        app.buttons["list.settings"].tap()
        scroll(to: app.buttons["settings.deleteAll"], in: app)
        app.buttons["settings.deleteAll"].tap()
        XCTAssertTrue(text(containing: "ein zweites Hidden Pocket", in: app).appears(within: 5),
                      "A reset deletes the hidden vault as well, and says so")
        app.terminate()

        let relaunched = launch(reset: false, arguments: arguments)
        unlock(relaunched)
        XCTAssertTrue(relaunched.buttons["list.add"].appears(within: 5))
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
        XCTAssertTrue(app.staticTexts["lock.secretOfJoinedVaultHint"].appears(within: 30))
        XCTAssertTrue(app.staticTexts["lock.secretOfJoinedVaultHint"].label.contains("Setze dieses Gerät nicht zurück"))
        XCTAssertFalse(app.buttons["list.add"].exists)
        XCTAssertFalse(app.secureTextFields["lock.password"].exists, "The other vault's key comes before its password")
        typeWords(String(repeating: "aban ", count: 23) + "art", into: "lock.secret", in: app)
        waitForWords(24, in: "lock.secret", of: app)
        tap(app.buttons["lock.secret.submit"], until: app.staticTexts["lock.joinedElsewhereHint"])

        XCTAssertTrue(app.staticTexts["lock.joinedElsewhereHint"].appears(within: 5))
        unlock(app)
        XCTAssertTrue(app.staticTexts["lock.error"].appears(within: 10), "This device's old password opens nothing any more")
        unlock(app, with: otherPassword)
        XCTAssertTrue(app.buttons["list.add"].appears(within: 10))
        XCTAssertTrue(cardRow(endingIn: "4242", in: app).appears(within: 5), "Its own entries came along")
        XCTAssertTrue(app.collectionViews.staticTexts["Main Card"].exists)
        XCTAssertFalse(app.buttons["home.separateVault.open"].exists)
    }

    @MainActor
    func testResetOnADeviceWhoseVaultWasTakenOverSaysWhatItDeletes() {
        let first = launchUnlocked()
        first.terminate()

        let app = launch(reset: false, arguments: ["--other-device-takes-this-vault-over", "Stuhl-7350", password])
        unlock(app)
        XCTAssertTrue(app.staticTexts["lock.secretOfJoinedVaultHint"].appears(within: 30))
        scroll(to: app.buttons["lock.forgotPassword"], in: app)
        app.buttons["lock.forgotPassword"].tap()

        XCTAssertTrue(text(containing: "Zurücksetzen löscht hier das gemeinsame Hidden Pocket", in: app).appears(within: 5))
        XCTAssertTrue(text(containing: "Tresorschlüssel und dem Passwort des anderen Hidden Pocket", in: app).exists)
    }
}
