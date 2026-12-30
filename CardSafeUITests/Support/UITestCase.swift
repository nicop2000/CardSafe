import XCTest

class UITestCase: XCTestCase {
    let password = "Tisch-4821"

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        SimulatorBiometrics.unenroll()
    }

    override func tearDownWithError() throws {
        SimulatorBiometrics.unenroll()
    }

    // MARK: - Helpers

    @MainActor
    func secretWords(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "secret.words").firstMatch
    }

    /// The 24 words as the app shows them, read off the screen like a person would.
    @MainActor
    func shownWords(in app: XCUIApplication) -> [String] {
        let shown = secretWords(in: app)
        XCTAssertTrue(shown.appears(within: 5))
        return shown.label.split(separator: " ").map(String.init).filter { $0.allSatisfy(\.isLetter) }
    }

    @MainActor
    func scroll(to element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<4 where !(element.exists && element.isHittable) {
            app.swipeUp()
        }
    }

    @MainActor
    func text(containing part: String, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    @MainActor
    func turnOnSync(in app: XCUIApplication) {
        let toggle = app.switches["settings.sync"]
        if !toggle.appears(within: 3) {
            app.swipeUp()
        }
        // A tap while the list still coasts only stops it.
        for _ in 0..<3 where toggle.value as? String != "1" {
            toggle.switches.firstMatch.tap()
            _ = poll(for: 2) { toggle.value as? String == "1" }
        }
    }

    @MainActor
    func openNewCard(in app: XCUIApplication) {
        open("list.addCard", in: app, until: app.textFields["card.number"])
    }

    @MainActor
    func openNewNote(in app: XCUIApplication) {
        open("list.addNote", in: app, until: app.textFields["note.title"])
    }

    @MainActor
    private func open(_ item: String, in app: XCUIApplication, until form: XCUIElement) {
        app.buttons["list.add"].tap()
        tap(app.buttons[item], until: form)
    }

    /// A tap now and then has no effect: on an entry of a menu on a busy simulator, right after the Face ID
    /// overlay is gone, or while a list still coasts. So it is repeated as long as what it brings is missing.
    /// Only for a tap that changes nothing when it arrives a second time.
    @MainActor
    func tap(_ element: XCUIElement, until expected: XCUIElement) {
        var taps = 0
        while taps < 3, !expected.exists, element.appears(within: 5) {
            element.tap()
            taps += 1
            _ = expected.appears(within: 3)
        }
    }

    /// Leaves a page by its button and waits until the page is gone, so that the next tap does not land on it.
    /// The tap is repeated while the page stays, for the same reason as above.
    @MainActor
    func leave(by button: XCUIElement) {
        var taps = 0
        while taps < 3, button.exists {
            button.tap()
            taps += 1
            _ = button.disappears(within: 3)
        }
        XCTAssertFalse(button.exists, "Still on the page of \(button)")
    }

    @MainActor
    func addNote(title: String, content: String, in app: XCUIApplication) {
        openNewNote(in: app)
        type(title, into: app.textFields["note.title"])
        let editor = app.textViews["note.content"]
        editor.tap()
        editor.typeText(content)
        app.buttons["note.save"].tap()
        XCTAssertTrue(app.collectionViews.staticTexts[title].appears(within: 5))
    }

    @MainActor
    /// Unless a test is about the recovery sheet itself, the app takes it as kept: the setup does not end
    /// before 24 words were copied off the screen and three of them typed in again.
    func launch(reset: Bool, arguments: [String] = [], sheetIsKept: Bool = true, animated: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"] + arguments
        if !animated {
            app.launchArguments.append("--no-animations")
        }
        if sheetIsKept {
            app.launchArguments.append("--recovery-sheet-kept")
        }
        if reset {
            app.launchArguments.append("--reset")
        }
        app.launch()
        return app
    }

    /// Starts at the entries of a new vault. The app sets it up by itself, as the setup would with the tests'
    /// password. The tests of the setup go through its pages.
    @MainActor
    func launchUnlocked(arguments: [String] = []) -> XCUIApplication {
        let app = launch(reset: true, arguments: arguments + ["--vault-open", password])
        XCTAssertTrue(app.buttons["list.add"].appears(within: 5))
        return app
    }

    @MainActor
    func setUpPassword(in app: XCUIApplication) {
        createPassword(in: app)
        finishSetup(in: app)
    }

    /// Leaves the closing page of the setup. The recovery sheet is taken as kept, so nothing follows it.
    @MainActor
    func finishSetup(in app: XCUIApplication) {
        leave(by: app.buttons["setup.finish"])
        declineToSavePassword(in: app)
    }

    /// iOS now and then offers to save a new password in the Passwords app, up to six seconds after its fields
    /// have left the screen. The offer covers the app, so nothing below it is found or tapped until it is gone.
    @MainActor
    func declineToSavePassword(in app: XCUIApplication) {
        let decline = app.buttons.matching(NSPredicate(format: "label IN %@", ["Not Now", "Jetzt nicht"])).firstMatch
        if decline.appears(within: 6) {
            decline.tap()
            _ = decline.disappears(within: 3)
        }
    }

    @MainActor
    func confirmWithAppPassword(in app: XCUIApplication, password: String = "Tisch-4821") {
        let field = app.alerts.secureTextFields["confirm.password"]
        XCTAssertTrue(field.appears(within: 5))
        field.typeText(password)
        app.alerts.buttons["OK"].tap()
        // Above a keyboard the alert moves up once its field has the focus, and a tap during that move misses the button.
        if !field.disappears(within: 2), (field.value as? String)?.contains("•") == true {
            app.alerts.buttons["OK"].tap()
        }
    }

    @MainActor
    func createPassword(in app: XCUIApplication) {
        tap(app.buttons["setup.new"], until: app.secureTextFields["setup.password"])
        type(password, into: app.secureTextFields["setup.password"])
        type(password, into: app.secureTextFields["setup.confirm"])
        app.buttons["setup.save"].tap()
        XCTAssertTrue(app.buttons["setup.finish"].appears(within: 5))
    }

    @MainActor
    func replaceText(in field: XCUIElement, with text: String) {
        XCTAssertTrue(field.appears(within: 5), "Missing field \(field)")
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 30) + text)
    }

    /// Types into the numbered word fields, beginning with the first. A space or a line break in `text` moves
    /// on to the next field, as it does for the user.
    @MainActor
    func typeWords(_ text: String, into identifier: String, in app: XCUIApplication) {
        type(text, into: app.textFields["\(identifier).word.0"])
    }

    /// The keys are sent faster than the app takes them, so what a field ends up showing is waited for.
    @MainActor
    func expect(_ expected: String, as attribute: String = "value", in element: XCUIElement,
                        _ message: String = "", line: UInt = #line) {
        let shown = { attribute == "label" ? element.label : element.value as? String }
        if !poll(for: 10, until: { element.exists && shown() == expected }) {
            XCTAssertEqual(shown(), expected, message, line: line)
        }
    }

    /// The keys are sent faster than the app takes them, so the count is waited for.
    @MainActor
    func waitForWords(_ count: Int, in identifier: String, of app: XCUIApplication) {
        let label = app.staticTexts["\(identifier).count"]
        XCTAssertTrue(poll(for: 15) { label.exists && label.label == "\(count) von 24 Wörtern" }, "Got \(label.label)")
    }

    @MainActor
    func keepScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func unlock(_ app: XCUIApplication, with password: String = "Tisch-4821") {
        type(password, into: app.secureTextFields["lock.password"])
        app.buttons["lock.unlock"].tap()
    }

    @MainActor
    func addCard(number: String, in app: XCUIApplication) {
        openNewCard(in: app)
        type(number, into: app.textFields["card.number"])
        app.buttons["card.save"].tap()
        XCTAssertTrue(cardRow(endingIn: "4242", in: app).appears(within: 5))
    }

    @MainActor
    func cardRow(endingIn lastFour: String, in app: XCUIApplication) -> XCUIElement {
        app.collectionViews.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "•••• " + lastFour)).firstMatch
    }

    /// Returns once the Face ID prompt is up. Nothing a test can see tells that, so it goes by time: two seconds
    /// after the permission was given, or the three seconds in which nobody asked for it.
    @MainActor
    func awaitFaceIDPrompt() {
        let permissionAlert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if permissionAlert.appears(within: 3) {
            permissionAlert.buttons.element(boundBy: permissionAlert.buttons.count - 1).tap()
            sleep(2)
        }
    }

    /// Shows the face until it has done its work. The question for the permission, and with it the prompt,
    /// now and then comes later than `awaitFaceIDPrompt` waits, and a face shown before the prompt is lost.
    @MainActor
    func matchFace(within timeout: TimeInterval, until done: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: timeout)
        repeat {
            awaitFaceIDPrompt()
            SimulatorBiometrics.matchFace()
            if poll(for: 3, until: done) {
                return true
            }
        } while Date() < deadline
        return false
    }

    @MainActor
    func type(_ text: String, into field: XCUIElement) {
        XCTAssertTrue(field.appears(within: 5), "Missing field \(field)")
        field.tap()
        // A tap right after the Face ID overlay is gone now and then has no effect.
        if !poll(for: 2, until: { field.hasFocus }) {
            field.tap()
        }
        field.typeText(text)
    }
}

/// XCTest's own waits look for the first time a second after they were asked, also at what is already there.
@MainActor
func poll(for timeout: TimeInterval, until condition: () -> Bool) -> Bool {
    let deadline = Date(timeIntervalSinceNow: timeout)
    while !condition() {
        guard Date() < deadline else { return false }
        Thread.sleep(forTimeInterval: 0.1)
    }
    return true
}

extension XCUIElement {
    @MainActor
    func appears(within timeout: TimeInterval) -> Bool {
        poll(for: timeout) { exists }
    }

    @MainActor
    func disappears(within timeout: TimeInterval) -> Bool {
        poll(for: timeout) { !exists }
    }

    @MainActor
    var hasFocus: Bool {
        value(forKey: "hasKeyboardFocus") as? Bool ?? false
    }
}
