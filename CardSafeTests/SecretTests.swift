import CryptoKit
import Foundation
import KeychainManager
import Testing
@testable import CardSafe

/// A device is a vault with its own defaults and its own place for the secret. The keychain items are
/// the ones iCloud carries, so every device works on the same.
@Suite("The vault's secret", .serialized)
@MainActor
final class SecretTests {
    private let manager = KeychainManager(serviceName: "SecretTests", accessGroup: nil)
    private let phoneSecrets = VaultSecretStore(service: "SecretTests.secret.phone")
    private let tabletSecrets = VaultSecretStore(service: "SecretTests.secret.tablet")
    private let phoneKeys = DeviceKeyStore(service: "SecretTests.deviceKey.phone")
    private let tabletKeys = DeviceKeyStore(service: "SecretTests.deviceKey.tablet")
    private let attempts = FailedAttemptStore(service: "SecretTests.attempts")
    /// What BIP-39 publishes for 32 zero bytes.
    private let zeroPhrase = Array(repeating: "abandon", count: 23).joined(separator: " ") + " art"
    private let askedPositions = [3, 11, 24]

    init() {
        try? manager.wipeKeychain()
        phoneSecrets.delete()
        tabletSecrets.delete()
        phoneKeys.delete()
        tabletKeys.delete()
        attempts.reset()
    }

    deinit {
        try? manager.wipeKeychain()
        phoneSecrets.delete()
        tabletSecrets.delete()
        phoneKeys.delete()
        tabletKeys.delete()
        attempts.reset()
    }

    private func makeVault(
        _ name: String, secrets: VaultSecretStore, defaults: UserDefaults? = nil, biometricKey: DataKey? = nil) -> Vault {
        let storage = KeychainAccessor(
            keychainManager: manager, biometricKeys: BiometricKeyStore(service: "SecretTests.biometric"),
            failedAttempts: attempts, secret: secrets, deviceKey: secrets === phoneSecrets ? phoneKeys : tabletKeys)
        return Vault(storage: storage, iterations: 10, syncEnabled: { false }, defaults: defaults ?? makeDefaults(),
                     device: { DeviceDescription(name: name, kind: .phone) },
                     promptForBiometricKey: { _, _ in biometricKey },
                     recoveryPositions: { [askedPositions] in askedPositions })
    }

    private func makeDefaults() -> UserDefaults {
        let name = "SecretTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// A phone that created the vault with a card in it, and the words it shows for its secret.
    private func makePhone() async throws -> (phone: Vault, phrase: String) {
        let phone = makeVault("Phone", secrets: phoneSecrets)
        #expect(await phone.createPassword("secret-12"))
        try phone.save(Card.visa)
        return (phone, try #require(phone.secretToShow).phrase)
    }

    /// A tablet that received the vault through iCloud and was given the phone's words.
    private func makeJoinedTablet(phrase: String) async -> Vault {
        let tablet = makeVault("Tablet", secrets: tabletSecrets)
        #expect(tablet.enterSecret(phrase: phrase) == nil)
        #expect(await tablet.unlock(password: "secret-12"))
        return tablet
    }

    // MARK: - A device without the secret

    @Test("A device that only received the vault opens it with no password until it is given the secret")
    func secondDeviceNeedsTheSecret() async throws {
        let (_, phrase) = try await makePhone()
        let tablet = makeVault("Tablet", secrets: tabletSecrets)
        #expect(tablet.state == .locked)
        #expect(tablet.missingSecret == .neverReceived)

        #expect(await tablet.unlock(password: "secret-12") == false)
        for _ in 0...FailedAttempts.freeAttempts {
            #expect(await tablet.unlock(password: "wrong-one") == false)
        }
        #expect(tablet.state == .locked)
        #expect(tablet.cards().isEmpty)
        #expect(tablet.lockedOutUntil == nil, "No password was tried on anything, so none counts as wrong")

        #expect(tablet.enterSecret(phrase: phrase) == nil)
        #expect(tablet.missingSecret == nil)
        #expect(await tablet.unlock(password: "wrong-one") == false)
        #expect(await tablet.unlock(password: "secret-12"))
        #expect(tablet.cards() == [Card.visa])
    }

    @Test("A device that was given the secret keeps it across a relaunch")
    func secretSurvivesRelaunch() async throws {
        let (_, phrase) = try await makePhone()
        _ = await makeJoinedTablet(phrase: phrase)

        let relaunched = makeVault("Tablet", secrets: tabletSecrets)

        #expect(relaunched.missingSecret == nil)
        #expect(await relaunched.unlock(password: "secret-12"))
    }

    @Test("Words that are mistyped or belong to another vault are turned down and change nothing")
    func wrongCodesAreTurnedDown() async throws {
        let (_, phrase) = try await makePhone()
        let tablet = makeVault("Tablet", secrets: tabletSecrets)

        #expect(tablet.enterSecret(phrase: phrase + " abandon") == .unreadable)
        #expect(tablet.enterSecret(phrase: phrase.split(separator: " ").dropLast().joined(separator: " ") + " xyzzy") == .unreadable)
        #expect(tablet.enterSecret(phrase: "") == .unreadable)
        #expect(tablet.enterSecret(phrase: VaultSecret().phrase) == .ofAnotherVault)

        #expect(tablet.missingSecret == .neverReceived)
        #expect(await tablet.unlock(password: "secret-12") == false)
    }

    @Test("The secret is shown by an open vault only")
    func lockedVaultShowsNoSecret() async throws {
        let (phone, _) = try await makePhone()

        phone.lock()

        #expect(phone.secretToShow == nil)
    }

    @Test("Nothing that is stored next to the cards holds the secret")
    func secretIsNotAmongTheSyncedItems() async throws {
        let (phone, phrase) = try await makePhone()
        _ = await makeJoinedTablet(phrase: phrase)
        let secret = try #require(phone.secretToShow)
        let forms = [secret.bytes, Data(secret.bytes.base64EncodedString().utf8), Data(phrase.utf8)]

        for itemKey in manager.genericItems.allKeys() {
            let stored: Data = try manager.genericItems.fetchItem(key: itemKey)
            #expect(forms.allSatisfy { stored.range(of: $0) == nil }, "\(itemKey) holds the secret")
        }
    }

    // MARK: - Wrapping

    @Test("A key record and the right password do not lead to the data key without the record's secret")
    func recordAndPasswordAreNotEnough() throws {
        let secret = VaultSecret()
        let key = SymmetricKey(size: .bits256)
        let record = try VaultCrypto.makeRecord(password: "secret-12", secret: secret, dataKey: key, iterations: 10)
        let other = VaultSecret()
        // The record as somebody rewrites it who wants it to pass for one of their own secret.
        let relabelled = VaultKeyRecord(
            id: record.id, secretID: other.id, salt: record.salt, iterations: record.iterations, wrappedKey: record.wrappedKey)

        #expect(VaultCrypto.unwrap(record, password: "secret-12", secret: secret) == key)
        #expect(VaultCrypto.unwrap(record, password: "secret-12", secret: other) == nil)
        #expect(VaultCrypto.unwrap(relabelled, password: "secret-12", secret: other) == nil)
        #expect(VaultCrypto.unwrap(relabelled, password: "secret-12", secret: secret) == nil)
        #expect(VaultCrypto.unwrap(record, password: "wrong-one", secret: secret) == nil)
    }

    // MARK: - The words

    @Test("The word list is the one BIP-39 publishes: 2048 words in order, told apart by their first four letters")
    func wordList() {
        let list = Mnemonic.wordList

        #expect(list.count == 2048)
        #expect(list == list.sorted())
        #expect(Set(list.map { $0.prefix(4) }).count == 2048)
        #expect(list.first == "abandon")
        #expect(list.last == "zoo")
    }

    @Test("Bytes are written as the words BIP-39 publishes for them", arguments: [
        (Data(count: 16), Array(repeating: "abandon", count: 11) + ["about"]),
        (Data(count: 32), Array(repeating: "abandon", count: 23) + ["art"]),
        (Data(repeating: 0xFF, count: 32), Array(repeating: "zoo", count: 23) + ["vote"])
    ])
    func publishedVectors(bytes: Data, words: [String]) {
        #expect(Mnemonic.words(for: bytes) == words)
        #expect(Mnemonic.bytes(for: words) == bytes)
    }

    @Test("A secret is 24 words and comes back from them")
    func phraseRoundTrip() throws {
        let secret = VaultSecret()

        #expect(secret.words.count == 24)
        #expect(secret.phrase == secret.words.joined(separator: " "))
        #expect(VaultSecret(phrase: secret.phrase) == secret)
        #expect(VaultSecret() != secret)
        #expect(try #require(VaultSecret(phrase: zeroPhrase)).bytes == Data(count: 32))
    }

    @Test("The words are read in upper case, with extra spaces, line breaks, numbers in front and commas behind")
    func phraseToleratesFormatting() throws {
        let secret = VaultSecret()
        let words = secret.words
        let variants = [
            secret.phrase.uppercased(),
            "  " + words.joined(separator: "   ") + " \n",
            words.joined(separator: "\n"),
            words.enumerated().map { "\($0 + 1). \($1)" }.joined(separator: "\n"),
            words.enumerated().map { "\($0 + 1).\($1)" }.joined(separator: " "),
            words.enumerated().map { "\($0 + 1)) \($1.capitalized)," }.joined(separator: " ")
        ]

        for variant in variants {
            #expect(VaultSecret(phrase: variant) == secret, "\(variant)")
        }
    }

    @Test("A word that is not in the list, a missing or an added word is not a secret")
    func wrongWordIsRejected() {
        let words = zeroPhrase.split(separator: " ").map(String.init)

        #expect(VaultSecret(phrase: (["abandom"] + words.dropFirst()).joined(separator: " ")) == nil)
        #expect(VaultSecret(phrase: (["aban"] + words.dropFirst()).joined(separator: " ")) == nil)
        #expect(VaultSecret(phrase: words.dropLast().joined(separator: " ")) == nil)
        #expect(VaultSecret(phrase: (words + ["abandon"]).joined(separator: " ")) == nil)
        #expect(VaultSecret(phrase: "") == nil)
        // Twelve words are valid BIP-39, but they stand for 16 bytes.
        #expect(VaultSecret(phrase: Array(repeating: "abandon", count: 11).joined(separator: " ") + " about") == nil)
    }

    @Test("Words from the list in a combination whose checksum fails are not a secret")
    func failingChecksumIsRejected() {
        let words = zeroPhrase.split(separator: " ").map(String.init)

        #expect(VaultSecret(phrase: (words.dropLast() + ["about"]).joined(separator: " ")) == nil)
        #expect(VaultSecret(phrase: (["ability"] + words.dropFirst()).joined(separator: " ")) == nil)
        #expect(VaultSecret(phrase: (["art"] + words.dropFirst().dropLast() + ["abandon"]).joined(separator: " ")) == nil)
    }

    // MARK: - Typing the words

    @Test("A beginning that can only become one word counts as that word, and the count follows")
    func typedBeginningsStandForTheirWords() throws {
        var entry = PhraseEntry()
        entry.edit(0, to: "aban Zoo  add\nxyz ab")
        #expect(Array(entry.words.prefix(6)) == ["abandon", "zoo", "add", "xyz", "ab", ""])
        #expect(entry.phrase == "abandon zoo add xyz ab")
        #expect(entry.enteredCount == 3)

        let secret = VaultSecret()
        entry = PhraseEntry()
        for (index, word) in secret.words.enumerated() {
            entry.moveFocus(to: index)
            entry.edit(index, to: String(word.prefix(4)))
        }
        #expect(entry.enteredCount == 24, "The field the user is still in counts as well")
        #expect(entry.isComplete)
        #expect(VaultSecret(phrase: entry.phrase) == secret)
    }

    @Test("The word being typed is offered in full, and choosing it moves on to the next field")
    func typedWordIsCompleted() {
        var entry = PhraseEntry()
        entry.moveFocus(to: 1)
        entry.edit(1, to: "ab")
        #expect(entry.suggestions == ["abandon", "ability", "able"])
        entry.edit(1, to: "abo")
        #expect(entry.suggestions == ["about", "above"])

        entry.complete(with: "about")
        #expect(entry.words[1] == "about")
        #expect(entry.focus == 2)
        #expect(entry.suggestions.isEmpty)

        entry.edit(2, to: "zoo")
        #expect(entry.suggestions.isEmpty)
        entry.edit(2, to: "zo")
        #expect(entry.suggestions == ["zone", "zoo"])
    }

    @Test("Every beginning is written out as the one word it can become, and only then")
    func everyWordIsFoundByItsBeginning() {
        for word in Mnemonic.wordList {
            var entry = PhraseEntry()
            entry.edit(0, to: String(word.prefix(4)) + " ")
            #expect(entry.words[0] == word || Mnemonic.isWord(String(word.prefix(4))), "\(word)")
            entry.edit(1, to: word + " ")
            #expect(entry.words[1] == word)
        }
        var entry = PhraseEntry()
        entry.moveFocus(to: 0)
        entry.edit(0, to: "a")
        #expect(entry.suggestions == ["abandon", "ability", "able"])
        entry.edit(0, to: "zz")
        #expect(entry.suggestions.isEmpty)
    }

    @Test("A space or the return key ends a word, writes it out and moves to the next field")
    func endingAWordMovesOn() {
        var entry = PhraseEntry()
        entry.moveFocus(to: 0)
        entry.edit(0, to: "abst")
        #expect(entry.words[0] == "abst", "Nothing is written out under the fingers")
        #expect(entry.focus == 0)
        entry.edit(0, to: "abst ")
        #expect(entry.words[0] == "abstract")
        #expect(entry.focus == 1)

        entry.edit(1, to: "zoo")
        entry.advance()
        #expect(entry.focus == 2)
        entry.edit(2, to: " ")
        #expect(entry.focus == 2, "A space in an empty field goes nowhere")
        #expect(entry.words[2].isEmpty)
    }

    @Test("Behind the last field the keyboard closes")
    func lastField() {
        var entry = PhraseEntry()
        entry.moveFocus(to: 23)
        entry.edit(23, to: "zoo")
        entry.advance()
        #expect(entry.focus == nil)
        entry.advance()
        #expect(entry.focus == nil)
    }

    @Test("The delete key in an empty field goes back to the one before and leaves its word")
    func deletingInAnEmptyFieldGoesBack() {
        var entry = PhraseEntry()
        entry.moveFocus(to: 0)
        entry.edit(0, to: "zoo ")
        entry.stepBack()
        #expect(entry.focus == 0)
        #expect(entry.words[0] == "zoo")
        entry.stepBack()
        #expect(entry.focus == 0, "There is nothing before the first field")
    }

    @Test("Several words in one field are dealt out over the following ones, and all 24 may come at once")
    func severalWordsAreDistributed() throws {
        let secret = VaultSecret()
        var entry = PhraseEntry()
        entry.moveFocus(to: 0)
        entry.edit(0, to: secret.phrase)
        #expect(entry.words == secret.words)
        #expect(entry.focus == nil)
        #expect(entry.isComplete)

        entry = PhraseEntry()
        entry.moveFocus(to: 0)
        entry.edit(0, to: secret.numberedRows.joined().joined(separator: "\n"))
        #expect(entry.words == secret.words, "The numbers the sheet puts in front are no words")

        entry = PhraseEntry()
        entry.edit(21, to: "zoo zone able about above")
        #expect(Array(entry.words.suffix(3)) == ["zoo", "zone", "able"], "What does not fit is dropped")
        #expect(entry.focus == nil)

        entry = PhraseEntry()
        entry.edit(4, to: "zoo ab")
        #expect(entry.words[4] == "zoo")
        #expect(entry.words[5] == "ab")
        #expect(entry.focus == 5, "The last of them is still being typed")
        entry.edit(5, to: "ab zone ")
        #expect(entry.words[5] == "ab")
        #expect(entry.words[6] == "zone")
        #expect(entry.focus == 7)
    }

    @Test("A field is marked once it is left with something that is no word of the list")
    func fieldsThatHoldNoWordAreMarked() {
        var entry = PhraseEntry()
        entry.moveFocus(to: 0)
        entry.edit(0, to: "xyz")
        #expect(!entry.isMarked(0), "Not while it is being typed")
        entry.moveFocus(to: 1)
        #expect(entry.isMarked(0))
        entry.edit(1, to: "ab")
        entry.moveFocus(to: 2)
        #expect(entry.isMarked(1), "A beginning that could become several words is none of them")
        entry.edit(2, to: "abst")
        entry.moveFocus(to: nil)
        #expect(entry.words[2] == "abstract")
        #expect(!entry.isMarked(2))
        #expect(!entry.isMarked(3), "An empty field is not wrong, only missing")

        entry.moveFocus(to: 0)
        entry.edit(0, to: "zoo")
        entry.moveFocus(to: nil)
        #expect(!entry.isMarked(0))
        #expect(entry.enteredCount == 2)
    }

    // MARK: - Keeping the recovery sheet

    @Test("The sheet counts as kept only once all three words asked for are named")
    func sheetIsKeptAfterNamingTheWords() async throws {
        let defaults = makeDefaults()
        let phone = makeVault("Phone", secrets: phoneSecrets, defaults: defaults)
        #expect(await phone.createPassword("secret-12"))
        let words = try #require(phone.secretToShow).words
        let check = phone.makeRecoveryCheck()
        #expect(check.positions == askedPositions)
        let right = askedPositions.map { words[$0 - 1] }
        #expect(phone.recoverySheetIsKept == false)

        #expect(phone.confirmRecoverySheet(check, answers: ["", "", ""]) == false)
        #expect(phone.confirmRecoverySheet(check, answers: [right[0], right[1], "xyzzy"]) == false)
        #expect(phone.confirmRecoverySheet(check, answers: [right[0], right[1]]) == false)
        #expect(phone.confirmRecoverySheet(check, answers: [right[0], right[1], right[2] + " " + right[2]]) == false)
        if Set(right).count > 1 {
            #expect(phone.confirmRecoverySheet(check, answers: right.reversed()) == false)
        }
        #expect(phone.confirmRecoverySheet(check, answers: Array(words.prefix(3))) == (Array(words.prefix(3)) == right))
        #expect(phone.recoverySheetIsKept == false)

        #expect(phone.confirmRecoverySheet(check, answers: [right[0].uppercased(), " " + right[1] + " ", right[2]]))
        #expect(phone.recoverySheetIsKept)

        let relaunched = makeVault("Phone", secrets: phoneSecrets, defaults: defaults)
        #expect(await relaunched.unlock(password: "secret-12"))
        #expect(relaunched.recoverySheetIsKept)
    }

    @Test("A locked vault confirms nothing, and a new vault's sheet has to be kept anew")
    func keptSheetBelongsToItsSecret() async throws {
        let (phone, phrase) = try await makePhone()
        let words = phrase.split(separator: " ").map(String.init)
        let check = phone.makeRecoveryCheck()
        let right = askedPositions.map { words[$0 - 1] }

        phone.lock()
        #expect(phone.confirmRecoverySheet(check, answers: right) == false)
        #expect(await phone.unlock(password: "secret-12"))
        #expect(phone.confirmRecoverySheet(check, answers: right))

        phone.wipe()
        #expect(phone.recoverySheetIsKept == false)
        #expect(await phone.createPassword("secret-12"))
        #expect(phone.recoverySheetIsKept == false)
    }

    @Test("A check that does not ask for three different words of the sheet confirms nothing",
          arguments: [[], [1, 1, 1], [1, 2], [0, 1, 2], [1, 2, 25], [1, 2, 3, 4]] as [[Int]])
    func malformedCheckIsRefused(positions: [Int]) async throws {
        let (phone, phrase) = try await makePhone()
        let words = phrase.split(separator: " ").map(String.init)
        let answers = positions.map { words.indices.contains($0 - 1) ? words[$0 - 1] : "" }

        #expect(phone.confirmRecoverySheet(RecoveryCheck(positions: positions), answers: answers) == false)
        #expect(phone.recoverySheet == .required)
    }

    @Test("A device that was given the words takes the sheet as kept, the device that made the vault does not")
    func enteringTheWordsKeepsTheSheet() async throws {
        let (phone, phrase) = try await makePhone()
        let tablet = await makeJoinedTablet(phrase: phrase)

        #expect(tablet.recoverySheet == .kept)
        #expect(phone.recoverySheet == .required)
        phone.lock()
        #expect(await phone.unlock(password: "secret-12"))
        #expect(phone.recoverySheet == .required, "What the tablet takes for granted says nothing to the device that has to make the sheet")
    }

    @Test("A sheet that is required stays required however the vault is opened, until the check is passed")
    func requiredSheetSurvivesRelaunch() async throws {
        let defaults = makeDefaults()
        let phone = makeVault("Phone", secrets: phoneSecrets, defaults: defaults)
        #expect(await phone.createPassword("secret-12"))
        #expect(phone.recoverySheet == .required)
        let record = try #require(KeychainAccessor(keychainManager: manager).vaultRecords().first)
        let secret = try #require(phone.secretToShow)
        let key = try #require(VaultCrypto.unwrap(record, password: "secret-12", secret: secret))
        let keyID = record.id

        let relaunched = makeVault("Phone", secrets: phoneSecrets, defaults: defaults)
        #expect(await relaunched.unlock(password: "secret-12"))
        #expect(relaunched.recoverySheet == .required)
        relaunched.lock()
        #expect(await relaunched.unlock(password: "secret-12"))
        #expect(relaunched.recoverySheet == .required)

        let withFaceID = makeVault("Phone", secrets: phoneSecrets, defaults: defaults, biometricKey: DataKey(id: keyID, key: key))
        #expect(await withFaceID.unlockWithBiometrics(reason: ""))
        #expect(withFaceID.recoverySheet == .required)

        let words = try #require(withFaceID.secretToShow).words
        #expect(withFaceID.confirmRecoverySheet(withFaceID.makeRecoveryCheck(), answers: askedPositions.map { words[$0 - 1] }))
        #expect(withFaceID.recoverySheet == .kept)
        let afterwards = makeVault("Phone", secrets: phoneSecrets, defaults: defaults)
        #expect(await afterwards.unlock(password: "secret-12"))
        #expect(afterwards.recoverySheet == .kept)
    }

    @Test("A note in the synced keychain that the sheet is kept does not lift the sheet a new vault requires")
    func forgedNoteDoesNotLiftTheRequiredSheet() async throws {
        let defaults = makeDefaults()
        let phone = makeVault("Phone", secrets: phoneSecrets, defaults: defaults)
        #expect(await phone.createPassword("secret-12"))
        let record = try #require(KeychainAccessor(keychainManager: manager).vaultRecords().first)

        // Anyone who reaches the keychain reads the secret's id off the key record and writes the note.
        try KeychainAccessor(keychainManager: manager).markSheetKept(secretID: record.secretID, sync: false)

        phone.checkAccess()
        #expect(phone.recoverySheet == .required)
        let relaunched = makeVault("Phone", secrets: phoneSecrets, defaults: defaults)
        #expect(await relaunched.unlock(password: "secret-12"))
        #expect(relaunched.recoverySheet == .required)
        #expect(AppScreen(state: relaunched.state, stage: .open, sheet: relaunched.recoverySheet) == .recoverySheet)
    }

    @Test("Once the check is passed on the device that made the vault, taking the synced note away does not bring the sheet back")
    func deletedNoteDoesNotRequireTheSheetAgain() async throws {
        let defaults = makeDefaults()
        let phone = makeVault("Phone", secrets: phoneSecrets, defaults: defaults)
        #expect(await phone.createPassword("secret-12"))
        let words = try #require(phone.secretToShow).words
        #expect(phone.confirmRecoverySheet(phone.makeRecoveryCheck(), answers: askedPositions.map { words[$0 - 1] }))
        let notes = manager.genericItems.allKeys().filter { $0.hasPrefix("sheetKept.") }
        #expect(notes.count == 1)

        for note in notes {
            try manager.genericItems.deleteItem(key: note)
        }

        phone.checkAccess()
        #expect(phone.recoverySheet == .kept)
        let relaunched = makeVault("Phone", secrets: phoneSecrets, defaults: defaults)
        #expect(await relaunched.unlock(password: "secret-12"))
        #expect(relaunched.recoverySheet == .kept)
    }

    // MARK: - A forgotten password

    /// The phone locked, with somebody in front of it who has forgotten the password.
    private func makeForgetfulPhone(
        recognised: Bool = true, key otherKey: DataKey? = nil) async throws -> (phone: Vault, defaults: UserDefaults, phrase: String) {
        let defaults = makeDefaults()
        let phone = makeVault("Phone", secrets: phoneSecrets, defaults: defaults)
        #expect(await phone.createPassword("secret-12"))
        try phone.save(Card.visa)
        let secret = try #require(phone.secretToShow)
        let record = try #require(KeychainAccessor(keychainManager: manager).vaultRecords().first)
        let key = DataKey(id: record.id, key: try #require(VaultCrypto.unwrap(record, password: "secret-12", secret: secret)))
        let locked = makeVault("Phone", secrets: phoneSecrets, defaults: defaults, biometricKey: recognised ? otherKey ?? key : nil)
        #expect(locked.state == .locked)
        return (locked, defaults, secret.phrase)
    }

    @Test("Face ID and the words of the sheet replace a forgotten password, and entries, sheet and lock stay")
    func forgottenPasswordIsReplaced() async throws {
        let (phone, _, phrase) = try await makeForgetfulPhone()
        for _ in 0..<5 {
            #expect(await phone.unlock(password: "wrong-one") == false)
        }
        #expect(phone.lockedOutUntil != nil)
        let secret = try phone.secretOfThisVault(phrase: phrase).get()

        #expect(await phone.replaceForgottenPassword(with: "secret-34", secret: secret, reason: "") == .replaced)

        #expect(phone.state == .locked, "The new password has to be entered once")
        #expect(phone.lockedOutUntil == nil)
        #expect(await phone.unlock(password: "secret-12") == false)
        #expect(await phone.unlock(password: "secret-34"))
        #expect(phone.cards() == [Card.visa])
        #expect(phone.secretToShow?.phrase == phrase)
    }

    @Test("Another device opens the vault with the password that replaced the forgotten one, without new words")
    func forgottenPasswordIsReplacedForOtherDevices() async throws {
        let (phone, _, phrase) = try await makeForgetfulPhone()
        let tablet = await makeJoinedTablet(phrase: phrase)
        tablet.lock()
        let secret = try phone.secretOfThisVault(phrase: phrase).get()

        #expect(await phone.replaceForgottenPassword(with: "secret-34", secret: secret, reason: "") == .replaced)

        #expect(tablet.missingSecret == nil)
        #expect(await tablet.unlock(password: "secret-12") == false)
        #expect(await tablet.unlock(password: "secret-34"))
        #expect(tablet.cards() == [Card.visa])
    }

    @Test("Without a face the words of the sheet replace nothing")
    func sheetAloneReplacesNoPassword() async throws {
        let (phone, _, phrase) = try await makeForgetfulPhone(recognised: false)
        let secret = try phone.secretOfThisVault(phrase: phrase).get()

        #expect(await phone.replaceForgottenPassword(with: "secret-34", secret: secret, reason: "") == .notConfirmed)

        #expect(await phone.unlock(password: "secret-34") == false)
        #expect(await phone.unlock(password: "secret-12"))
    }

    @Test("Words that are not those of this vault are refused, and a secret passed on all the same replaces nothing")
    func foreignWordsReplaceNoPassword() async throws {
        let (phone, _, _) = try await makeForgetfulPhone()
        let foreign = VaultSecret()

        #expect(throws: Vault.SecretRejection.unreadable) { try phone.secretOfThisVault(phrase: "abstract zone").get() }
        #expect(throws: Vault.SecretRejection.ofAnotherVault) { try phone.secretOfThisVault(phrase: foreign.phrase).get() }
        #expect(await phone.replaceForgottenPassword(with: "secret-34", secret: foreign, reason: "") == .vaultChanged)

        #expect(await phone.unlock(password: "secret-12"))
    }

    @Test("A copy of a key that is not the one in use replaces no password")
    func staleBiometricCopyReplacesNoPassword() async throws {
        let (phone, defaults, phrase) = try await makeForgetfulPhone(key: DataKey(id: UUID(), key: SymmetricKey(size: .bits256)))
        let secret = try phone.secretOfThisVault(phrase: phrase).get()

        #expect(await phone.replaceForgottenPassword(with: "secret-34", secret: secret, reason: "") == .vaultChanged)

        let relaunched = makeVault("Phone", secrets: phoneSecrets, defaults: defaults)
        #expect(await relaunched.unlock(password: "secret-34") == false)
        #expect(await relaunched.unlock(password: "secret-12"))
        #expect(relaunched.cards() == [Card.visa])
    }

    @Test("A device that was never shown the password, as after a reinstall, cannot replace it")
    func deviceWithoutPinReplacesNoPassword() async throws {
        let (_, _, phrase) = try await makeForgetfulPhone()
        let record = try #require(KeychainAccessor(keychainManager: manager).vaultRecords().first)
        let secret = try #require(VaultSecret(phrase: phrase))
        let key = DataKey(id: record.id, key: try #require(VaultCrypto.unwrap(record, password: "secret-12", secret: secret)))
        let reinstalled = makeVault("Phone", secrets: phoneSecrets, biometricKey: key)

        #expect(reinstalled.canReplaceForgottenPassword == false)
        #expect(await reinstalled.replaceForgottenPassword(with: "secret-34", secret: secret, reason: "") == .vaultChanged)

        #expect(await reinstalled.unlock(password: "secret-12"))
    }

    @Test("Face ID confirms inside the open app when it gives out the key the vault is open with")
    func biometricMatchConfirms() async throws {
        let (phone, _, _) = try await makeForgetfulPhone()
        #expect(await phone.confirmWithBiometrics(reason: "") == false, "A locked vault confirms nothing")
        #expect(await phone.unlock(password: "secret-12"))
        #expect(await phone.confirmWithBiometrics(reason: ""))
    }

    @Test("Without a match, or with the copy of another key, Face ID confirms nothing", arguments: [true, false])
    func missingOrForeignBiometricKeyConfirmsNothing(recognised: Bool) async throws {
        let (phone, _, _) = try await makeForgetfulPhone(
            recognised: recognised, key: DataKey(id: UUID(), key: SymmetricKey(size: .bits256)))
        #expect(await phone.unlock(password: "secret-12"))
        #expect(await phone.confirmWithBiometrics(reason: "") == false)
        #expect(phone.state == .unlocked)
    }

    // A simulator has no face enrolled. A Mac may well have a finger.
    @Test("Without biometric unlocking the way back from a forgotten password is not offered",
          .enabled(if: !Vault.deviceHasBiometrics))
    func forgottenPasswordNeedsBiometrics() async throws {
        let (phone, _, _) = try await makeForgetfulPhone()

        #expect(phone.canUnlockWithBiometrics == false)
        #expect(phone.canReplaceForgottenPassword == false)
    }

    @Test("Face ID opens nothing while the secret of the stored key record is not on this device",
          arguments: [true, false])
    func faceIDNeedsTheSecret(recordIsForged: Bool) async throws {
        let defaults = makeDefaults()
        let phone = makeVault("Phone", secrets: phoneSecrets, defaults: defaults)
        #expect(await phone.createPassword("secret-12"))
        try phone.save(Card.visa)
        let record = try #require(KeychainAccessor(keychainManager: manager).vaultRecords().first)
        let secret = try #require(phone.secretToShow)
        let key = try #require(VaultCrypto.unwrap(record, password: "secret-12", secret: secret))
        if recordIsForged {
            // Somebody who reaches the keychain overwrites the record with one that names another secret.
            let forged = try VaultCrypto.makeRecord(
                id: record.id, password: "secret-12", secret: VaultSecret(), dataKey: SymmetricKey(size: .bits256), iterations: 10)
            try KeychainAccessor(keychainManager: manager).save(record: forged, sync: false)
        } else {
            phoneSecrets.delete()
        }

        let withFaceID = makeVault("Phone", secrets: phoneSecrets, defaults: defaults, biometricKey: DataKey(id: record.id, key: key))
        let opened = await withFaceID.unlockWithBiometrics(reason: "")

        #expect(opened == false)
        #expect(withFaceID.state == .locked)
        #expect(withFaceID.cards().isEmpty)
        #expect(withFaceID.missingSecret != nil, "The lock screen says what is missing")
        #expect(AppScreen(state: withFaceID.state, stage: .open, sheet: withFaceID.recoverySheet) != .content)
    }

    @Test("Three different words of the 24 are asked for, in the order of the sheet")
    func askedPositionsAreDistinct() {
        for _ in 0..<50 {
            let positions = RecoveryCheck.randomPositions()
            #expect(positions.count == 3)
            #expect(Set(positions).count == 3)
            #expect(positions == positions.sorted())
            #expect(positions.allSatisfy { (1...24).contains($0) })
        }
    }

    // MARK: - Changes on another device

    @Test("After a password change a device that has the secret opens with the new password")
    func passwordChangeReachesSecondDevice() async throws {
        let (phone, phrase) = try await makePhone()
        let tablet = await makeJoinedTablet(phrase: phrase)
        tablet.lock()

        #expect(await phone.changePassword(to: "secret-34"))

        #expect(tablet.missingSecret == nil)
        #expect(await tablet.unlock(password: "secret-12") == false)
        #expect(await tablet.unlock(password: "secret-34"))
        #expect(tablet.cards() == [Card.visa])
    }

    @Test("Neither a password change nor taking a device of one's own off the list replaces the secret")
    func secretStaysWithoutAnUnknownDevice() async throws {
        let (phone, phrase) = try await makePhone()
        let tablet = await makeJoinedTablet(phrase: phrase)

        #expect(await phone.changePassword(to: "secret-34"))
        #expect(await phone.exclude(deviceID: tablet.thisDeviceID, .noLongerUsed) == .excluded)

        #expect(try #require(phone.secretToShow).phrase == phrase)
        tablet.checkAccess()
        #expect(tablet.missingSecret == nil)
        #expect(await tablet.unlock(password: "secret-34"))
    }

    @Test("The second device can change the password and replace the key as well")
    func secondDeviceChangesPasswordAndKey() async throws {
        let (phone, phrase) = try await makePhone()
        let tablet = await makeJoinedTablet(phrase: phrase)

        #expect(await tablet.changePassword(to: "secret-34"))
        #expect(await tablet.exclude(deviceID: UUID(), .unknown(newPassword: "secret-56")) == .excluded)
        phone.checkAccess()

        // The tablet found the phone in the vault when it joined, so it sent the phone the new secret.
        #expect(phone.state == .locked)
        #expect(phone.missingSecret == nil)
        #expect(await phone.unlock(password: "secret-56"))
        #expect(phone.cards() == [Card.visa])
    }

    // MARK: - More than one secret

    @Test("Setting up anew while the vault was out of reach does not cost the device the secret of that vault")
    func setupAfterTheItemsVanished() async throws {
        let defaults = makeDefaults()
        let phone = makeVault("Phone", secrets: phoneSecrets, defaults: defaults)
        #expect(await phone.createPassword("secret-12"))
        try phone.save(Card.visa)
        var vanished: [String: Data] = [:]
        for itemKey in manager.genericItems.allKeys() {
            vanished[itemKey] = try manager.genericItems.fetchItem(key: itemKey)
            try manager.genericItems.deleteItem(key: itemKey)
        }
        let relaunched = makeVault("Phone", secrets: phoneSecrets, defaults: defaults)
        #expect(relaunched.state == .setupRequired)
        #expect(await relaunched.createPassword("secret-12"))
        try relaunched.save(Card.amex)
        relaunched.lock()

        // The first vault comes back, next to the one that was set up in the meantime.
        for (itemKey, data) in vanished where !itemKey.hasPrefix("device.") {
            try manager.genericItems.saveItem(item: data, key: itemKey, synchronize: false)
        }

        #expect(phoneSecrets.all().count == 2)
        #expect(await relaunched.unlock(password: "secret-12"))
        #expect(Set(relaunched.cards()) == [Card.visa, Card.amex])
    }

    @Test("Entering the words of another vault does not cost the device the secret of the first")
    func wordsOfAnotherVaultKeepTheFirstSecret() async throws {
        let (phone, oldPhrase) = try await makePhone()
        let tablet = await makeJoinedTablet(phrase: oldPhrase)
        tablet.lock()
        var first: [String: Data] = [:]
        for itemKey in manager.genericItems.allKeys() {
            first[itemKey] = try manager.genericItems.fetchItem(key: itemKey)
        }
        phone.wipe()
        #expect(await phone.createPassword("secret-34"))
        let newPhrase = try #require(phone.secretToShow).phrase
        tablet.checkAccess()
        #expect(tablet.enterSecret(phrase: newPhrase) == nil)
        #expect(await tablet.unlock(password: "secret-34") == false)
        #expect(tablet.foundDifferentVault)

        try manager.wipeKeychain()
        for (itemKey, data) in first {
            try manager.genericItems.saveItem(item: data, key: itemKey, synchronize: false)
        }
        tablet.checkAccess()

        #expect(tablet.missingSecret == nil)
        #expect(await tablet.unlock(password: "secret-12"))
        #expect(tablet.cards() == [Card.visa])
    }

    @Test("A vault with another secret that arrives while the password is asked for leads to the secret being asked for, not to a wrong password")
    func otherVaultArrivesAtThePasswordField() async throws {
        let (phone, phrase) = try await makePhone()
        let tablet = await makeJoinedTablet(phrase: phrase)
        tablet.lock()
        #expect(tablet.missingSecret == nil)
        phone.wipe()
        #expect(await phone.createPassword("secret-12"))

        for _ in 0...FailedAttempts.freeAttempts {
            #expect(await tablet.unlock(password: "secret-12") == false)
        }

        #expect(tablet.missingSecret == .ofAnotherVault)
        #expect(tablet.lockedOutUntil == nil, "No password was tried on anything, so none counts as wrong")
    }

    // MARK: - Reset
    // MARK: - Reset

    @Test("Resetting removes the secret, and the next vault gets a new one")
    func wipeRemovesTheSecret() async throws {
        let (phone, phrase) = try await makePhone()

        phone.wipe()

        #expect(phoneSecrets.all().isEmpty)
        #expect(phone.state == .setupRequired)
        #expect(await phone.createPassword("secret-12"))
        #expect(try #require(phone.secretToShow).phrase != phrase)
    }

    // MARK: - Another vault

    @Test("A device that finds another vault needs that vault's secret first and is then asked whether to take it over")
    func differentVaultNeedsItsOwnSecret() async throws {
        let (phone, oldPhrase) = try await makePhone()
        let tablet = await makeJoinedTablet(phrase: oldPhrase)
        tablet.lock()
        phone.wipe()
        #expect(await phone.createPassword("secret-12"))
        try phone.save(Card.amex)
        let newPhrase = try #require(phone.secretToShow).phrase

        tablet.checkAccess()
        #expect(tablet.state == .locked)
        #expect(tablet.missingSecret == .ofAnotherVault)
        #expect(await tablet.unlock(password: "secret-12") == false)
        #expect(tablet.foundDifferentVault == false)
        #expect(tablet.enterSecret(phrase: oldPhrase) == .ofAnotherVault)

        #expect(tablet.enterSecret(phrase: newPhrase) == nil)
        #expect(tablet.missingSecret == nil)
        #expect(await tablet.unlock(password: "secret-12") == false)
        #expect(tablet.foundDifferentVault)
        #expect(tablet.state == .locked)

        tablet.acceptDifferentVault()
        #expect(await tablet.unlock(password: "secret-12"))
        #expect(tablet.cards() == [Card.amex])
    }
}
