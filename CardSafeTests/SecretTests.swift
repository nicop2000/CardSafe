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
    private let attempts = FailedAttemptStore(service: "SecretTests.attempts")
    /// The bytes 1 to 32.
    private let knownCode = "CSK1-0410-6105-0R3G-G28A-1C60-T3GF-208H-44RM-2MB1-E60S-38DH-R78Y-3WG7-Z30Y"

    init() {
        try? manager.wipeKeychain()
        phoneSecrets.delete()
        tabletSecrets.delete()
        attempts.reset()
    }

    deinit {
        try? manager.wipeKeychain()
        phoneSecrets.delete()
        tabletSecrets.delete()
        attempts.reset()
    }

    private func makeVault(_ name: String, secrets: VaultSecretStore, defaults: UserDefaults? = nil) -> Vault {
        let storage = KeychainAccessor(
            keychainManager: manager, biometricKeys: BiometricKeyStore(service: "SecretTests.biometric"),
            failedAttempts: attempts, secret: secrets)
        return Vault(storage: storage, iterations: 10, syncEnabled: { false }, defaults: defaults ?? makeDefaults(),
                     device: { DeviceDescription(name: name, kind: .phone) })
    }

    private func makeDefaults() -> UserDefaults {
        let name = "SecretTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// A phone that created the vault with a card in it, and the code it shows for its secret.
    private func makePhone() async throws -> (phone: Vault, code: String) {
        let phone = makeVault("Phone", secrets: phoneSecrets)
        #expect(await phone.createPassword("secret-12"))
        try phone.save(Card.visa)
        return (phone, try #require(phone.secretToShow).code)
    }

    /// A tablet that received the vault through iCloud and was shown the phone's code.
    private func makeJoinedTablet(code: String) async -> Vault {
        let tablet = makeVault("Tablet", secrets: tabletSecrets)
        #expect(tablet.enterSecret(code: code) == .accepted)
        #expect(await tablet.unlock(password: "secret-12"))
        return tablet
    }

    // MARK: - A device without the secret

    @Test("A device that only received the vault opens it with no password until it is given the secret")
    func secondDeviceNeedsTheSecret() async throws {
        let (_, code) = try await makePhone()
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

        #expect(tablet.enterSecret(code: code) == .accepted)
        #expect(tablet.missingSecret == nil)
        #expect(await tablet.unlock(password: "wrong-one") == false)
        #expect(await tablet.unlock(password: "secret-12"))
        #expect(tablet.cards() == [Card.visa])
    }

    @Test("A device that was given the secret keeps it across a relaunch")
    func secretSurvivesRelaunch() async throws {
        let (_, code) = try await makePhone()
        _ = await makeJoinedTablet(code: code)

        let relaunched = makeVault("Tablet", secrets: tabletSecrets)

        #expect(relaunched.missingSecret == nil)
        #expect(await relaunched.unlock(password: "secret-12"))
    }

    @Test("A code that is mistyped or belongs to another vault is turned down and changes nothing")
    func wrongCodesAreTurnedDown() async throws {
        let (_, code) = try await makePhone()
        let tablet = makeVault("Tablet", secrets: tabletSecrets)

        #expect(tablet.enterSecret(code: String(code.dropLast()) + (code.hasSuffix("0") ? "1" : "0")) == .unreadable)
        #expect(tablet.enterSecret(code: "") == .unreadable)
        #expect(tablet.enterSecret(code: VaultSecret().code) == .ofAnotherVault)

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
        let (phone, code) = try await makePhone()
        _ = await makeJoinedTablet(code: code)
        let secret = try #require(phone.secretToShow)
        let forms = [secret.bytes, Data(secret.bytes.base64EncodedString().utf8), Data(code.utf8)]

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

    // MARK: - The code

    @Test("A secret comes back from its code, and the code has the documented form")
    func codeRoundTrip() throws {
        let secret = VaultSecret()

        #expect(VaultSecret(code: secret.code) == secret)
        #expect(secret.code.wholeMatch(of: #/CSK1(-[0-9A-HJKMNP-TV-Z]{4}){14}/#) != nil)
        #expect(VaultSecret() != secret)

        let known = try #require(VaultSecret(code: knownCode))
        #expect(known.bytes == Data(1...32))
        #expect(known.code == knownCode)
    }

    @Test("A code is read in lower case, with spaces, line breaks or nothing between the groups, and with look-alike letters")
    func codeToleratesFormatting() throws {
        let secret = try #require(VaultSecret(code: knownCode))
        let variants = [
            knownCode.lowercased(),
            knownCode.replacingOccurrences(of: "-", with: " "),
            knownCode.replacingOccurrences(of: "-", with: ""),
            "  " + knownCode.replacingOccurrences(of: "-", with: "\n") + "\n",
            knownCode.replacingOccurrences(of: "0", with: "O").replacingOccurrences(of: "1", with: "l"),
            knownCode.replacingOccurrences(of: "1", with: "I")
        ]

        for variant in variants {
            #expect(VaultSecret(code: variant) == secret, "\(variant)")
        }
    }

    @Test("A code with one wrong, missing or added character is not a code")
    func typoIsCaught() {
        let symbols = Array(knownCode)
        for index in symbols.indices where symbols[index] != "-" {
            var changed = symbols
            changed[index] = symbols[index] == "7" ? "8" : "7"
            #expect(VaultSecret(code: String(changed)) == nil, "Position \(index)")
        }
        #expect(VaultSecret(code: String(knownCode.dropLast())) == nil)
        #expect(VaultSecret(code: knownCode + "0") == nil)
        #expect(VaultSecret(code: String(knownCode.dropFirst(5))) == nil)
        #expect(VaultSecret(code: knownCode.replacingOccurrences(of: "CSK1", with: "CSK2")) == nil)
        #expect(VaultSecret(code: knownCode.replacingOccurrences(of: "-0410-", with: "-041U-")) == nil)
    }

    // MARK: - Changes on another device

    @Test("After a password change a device that has the secret opens with the new password")
    func passwordChangeReachesSecondDevice() async throws {
        let (phone, code) = try await makePhone()
        let tablet = await makeJoinedTablet(code: code)
        tablet.lock()

        #expect(await phone.changePassword(to: "secret-34"))

        #expect(tablet.missingSecret == nil)
        #expect(await tablet.unlock(password: "secret-12") == false)
        #expect(await tablet.unlock(password: "secret-34"))
        #expect(tablet.cards() == [Card.visa])
    }

    @Test("After the key was replaced a device that has the secret opens with the new password and needs no new code")
    func keyReplacementReachesSecondDevice() async throws {
        let (phone, code) = try await makePhone()
        let tablet = await makeJoinedTablet(code: code)

        #expect(await phone.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        try phone.save(Card.amex)
        tablet.checkAccess()

        #expect(tablet.state == .locked)
        #expect(tablet.missingSecret == nil)
        #expect(await tablet.unlock(password: "secret-12") == false)
        #expect(await tablet.unlock(password: "secret-34"))
        #expect(Set(tablet.cards()) == [Card.visa, Card.amex])
        #expect(try #require(phone.secretToShow).code == code)
    }

    @Test("The second device can change the password and replace the key as well")
    func secondDeviceChangesPasswordAndKey() async throws {
        let (phone, code) = try await makePhone()
        let tablet = await makeJoinedTablet(code: code)

        #expect(await tablet.changePassword(to: "secret-34"))
        #expect(await tablet.exclude(deviceID: UUID(), .unknown(newPassword: "secret-56")) == .excluded)
        phone.checkAccess()

        #expect(phone.state == .locked)
        #expect(await phone.unlock(password: "secret-56"))
        #expect(phone.cards() == [Card.visa])
    }

    // MARK: - Reset

    @Test("Resetting removes the secret, and the next vault gets a new one")
    func wipeRemovesTheSecret() async throws {
        let (phone, code) = try await makePhone()

        phone.wipe()

        #expect(phoneSecrets.load() == nil)
        #expect(phone.state == .setupRequired)
        #expect(await phone.createPassword("secret-12"))
        #expect(try #require(phone.secretToShow).code != code)
    }

    // MARK: - Another vault

    @Test("A device that finds another vault needs that vault's secret first and is then asked whether to take it over")
    func differentVaultNeedsItsOwnSecret() async throws {
        let (phone, oldCode) = try await makePhone()
        let tablet = await makeJoinedTablet(code: oldCode)
        tablet.lock()
        phone.wipe()
        #expect(await phone.createPassword("secret-12"))
        try phone.save(Card.amex)
        let newCode = try #require(phone.secretToShow).code

        tablet.checkAccess()
        #expect(tablet.state == .locked)
        #expect(tablet.missingSecret == .ofAnotherVault)
        #expect(await tablet.unlock(password: "secret-12") == false)
        #expect(tablet.foundDifferentVault == false)
        #expect(tablet.enterSecret(code: oldCode) == .ofAnotherVault)

        #expect(tablet.enterSecret(code: newCode) == .accepted)
        #expect(tablet.missingSecret == nil)
        #expect(await tablet.unlock(password: "secret-12") == false)
        #expect(tablet.foundDifferentVault)
        #expect(tablet.state == .locked)

        tablet.acceptDifferentVault()
        #expect(await tablet.unlock(password: "secret-12"))
        #expect(tablet.cards() == [Card.amex])
    }
}
