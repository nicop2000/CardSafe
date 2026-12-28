import CryptoKit
import Foundation
import KeychainManager
import Testing
@testable import CardSafe

@Suite("Watch", .serialized)
@MainActor
final class WatchTests {
    private let manager = KeychainManager(serviceName: "WatchTests", accessGroup: nil)
    private let storage: KeychainAccessor
    private let store = WatchShareStore(service: "WatchTests.watch")
    /// The watch, with the app a real one runs.
    private let watch = LoopbackWatch()
    private lazy var share = WatchShare(store: store, link: watch)
    private lazy var defaults = freshDefaults("phone")

    init() {
        try? manager.wipeKeychain()
        storage = KeychainAccessor(keychainManager: manager, biometricKeys: BiometricKeyStore(service: "WatchTests.biometric"),
                                  failedAttempts: FailedAttemptStore(service: "WatchTests.attempts"),
                                  secret: VaultSecretStore(service: "WatchTests.secret"),
                                  deviceKey: DeviceKeyStore(service: "WatchTests.deviceKey"))
        storage.failedAttempts.reset()
        storage.secret.delete()
        storage.deviceKey.delete()
        store.deleteEverything()
    }

    deinit {
        try? manager.wipeKeychain()
        storage.failedAttempts.reset()
        storage.secret.delete()
        storage.deviceKey.delete()
        store.deleteEverything()
    }

    private func freshDefaults(_ name: String) -> UserDefaults {
        let suite = "WatchTests." + name + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private func makeVault() -> Vault {
        Vault(storage: storage, iterations: 10, syncEnabled: { false }, defaults: defaults, watch: share)
    }

    /// An open vault whose watch is switched on.
    private func makeVaultWithWatch() async -> Vault {
        let vault = makeVault()
        _ = await vault.createPassword("secret-12")
        #expect(await vault.switchOnWatch(password: "secret-12") == .on)
        return vault
    }

    /// What the watch shows when it is raised.
    private func watchSituation() async -> WatchSituation {
        await watch.client.setLookedAt(true)
        return watch.client.situation
    }

    private func item(_ card: Card) -> WatchListItem {
        WatchEntry(card).listItem
    }

    // MARK: - Switching on

    @Test("The watch is off until it is switched on, and an iPhone that is off hands out nothing")
    func offByDefault() async {
        let vault = makeVault()
        _ = await vault.createPassword("secret-12")
        try? vault.save(Card.visa)

        #expect(share.isOn == false)
        #expect(share.answer(.list(watchKey: Data())) == .off)
        #expect(share.answer(.entry(id: Card.visa.id, watchKey: try! WatchKey().fingerprint)) == .off)
        #expect(await watchSituation() == .off)

        vault.showOnWatch(true, entryID: Card.visa.id)
        #expect(share.sharedIDs.isEmpty)
        #expect(store.entryIDs().isEmpty)
    }

    @Test("Switching on takes the vault's password, and the watch's key is only asked for after it")
    func switchingOnNeedsThePassword() async throws {
        let vault = makeVault()
        _ = await vault.createPassword("secret-12")

        #expect(await vault.switchOnWatch(password: "wrong-one") == .wrongPassword)
        #expect(share.isOn == false)
        #expect(watch.keys.key == nil)
        #expect(try store.watchPublicKey() == nil)

        #expect(await vault.switchOnWatch(password: "secret-12") == .on)
        #expect(share.isOn)
        let key = try #require(watch.keys.key)
        #expect(try store.watchPublicKey() == key.publicKey)
        #expect(watch.phoneState == .on(watchKey: key.fingerprint))
        #expect(await watchSituation() == .empty)
    }

    @Test("A locked vault does not switch the watch on")
    func lockedVaultDoesNotSwitchOn() async {
        let vault = makeVault()
        _ = await vault.createPassword("secret-12")
        vault.lock()

        #expect(await vault.switchOnWatch(password: "secret-12") == .wrongPassword)
        #expect(share.isOn == false)
    }

    @Test("A watch that is out of reach, has no app or no passcode is not switched on, and says why")
    func watchThatCannotBeSwitchedOn() async {
        let vault = makeVault()
        _ = await vault.createPassword("secret-12")

        watch.obstacle = .notInReach
        // The password is not even asked for: a wrong one would be reported otherwise.
        #expect(await vault.switchOnWatch(password: "wrong-one") == .notInReach)
        watch.obstacle = .noWatchApp
        #expect(await vault.switchOnWatch(password: "secret-12") == .noWatchApp)
        watch.obstacle = .noWatch
        #expect(await vault.switchOnWatch(password: "secret-12") == .noWatch)

        watch.obstacle = nil
        watch.keys.deviceHasPasscode = false
        #expect(await vault.switchOnWatch(password: "secret-12") == .noPasscode)
        #expect(watch.keys.key == nil)
        #expect(share.isOn == false)
        #expect(await watchSituation() == .noPasscode)
    }

    // MARK: - Marked entries

    @Test("Only a marked entry gets a copy, only the watch's key opens it, and the watch reads it while the vault is locked")
    func markedEntryIsReadByTheWatch() async throws {
        let vault = await makeVaultWithWatch()
        try vault.save(Card.visa)
        try vault.save(Card.mastercard)

        vault.showOnWatch(true, entryID: Card.visa.id)

        #expect(share.sharedIDs == [Card.visa.id])
        #expect(store.entryIDs() == [Card.visa.id])
        let copy = try #require(try store.entry(id: Card.visa.id))
        #expect(try WatchKey().open(copy, as: .entry(id: Card.visa.id)) == nil)
        let digits = Data(Card.visa.paymentInfo.cardNumber.filter(\.isWholeNumber).utf8)
        #expect(copy.sealed.range(of: digits) == nil)

        vault.lock()
        #expect(vault.cards().isEmpty)
        #expect(await watchSituation() == .list([item(.visa)]))
        #expect(await watch.client.entry(id: Card.visa.id) == WatchEntry(Card.visa))
        #expect(await watch.client.entry(id: Card.mastercard.id) == nil)
        #expect(share.answer(.entry(id: Card.mastercard.id, watchKey: watch.keys.key!.fingerprint)) == .nothing)
    }

    @Test("The watch is not given a card's PIN")
    func pinStaysOnThePhone() async throws {
        let vault = await makeVaultWithWatch()
        let card = Card(
            id: "pin-card", name: "Giro", cardHolderName: "Kim", bank: "Bank",
            paymentInfo: PaymentInfo(cardNumber: "4242424242424242", expirationDate: Expiration(month: 3, year: 2031), cvv: "123"),
            cardType: .other, cardBranding: .visa, conditions: Conditions(), additionals: Additionals(pin: "9731", freeText: ""))
        try vault.save(card)
        vault.showOnWatch(true, entryID: card.id)
        _ = await watchSituation()

        let entry = try #require(await watch.client.entry(id: card.id))
        #expect(entry == .card(WatchCard(
            id: "pin-card", title: "Giro", holder: "Kim", number: "4242 4242 4242 4242", expiry: "03/31", securityCode: "123")))
        #expect(String(decoding: try JSONEncoder().encode(entry), as: UTF8.self).contains("9731") == false)
    }

    @Test("Editing a marked entry renews its copy, and deleting or unmarking it removes the copy")
    func copiesFollowTheEntries() async throws {
        let vault = await makeVaultWithWatch()
        var note = SecureNote(id: "note.1", title: "Wallet", content: "apfel birne")
        try vault.save(Card.visa)
        try vault.save(note)
        vault.showOnWatch(true, entryID: Card.visa.id)
        vault.showOnWatch(true, entryID: note.id)
        #expect(await watchSituation() == .list([item(.visa), WatchEntry(note).listItem]))

        note.title = "Wallet 2"
        note.content = "kirsche"
        try vault.save(note)
        #expect(await watchSituation() == .list([item(.visa), WatchEntry(note).listItem]))
        #expect(await watch.client.entry(id: note.id) == .note(WatchNote(id: "note.1", title: "Wallet 2", content: "kirsche")))

        vault.delete(itemID: Card.visa.id)
        #expect(store.entryIDs() == [note.id])
        #expect(await watchSituation() == .list([WatchEntry(note).listItem]))
        #expect(await watch.client.entry(id: Card.visa.id) == nil)

        vault.showOnWatch(false, entryID: note.id)
        #expect(store.entryIDs().isEmpty)
        #expect(share.sharedIDs.isEmpty)
        #expect(await watchSituation() == .empty)
        #expect(await watch.client.entry(id: note.id) == nil)
    }

    @Test("An entry that another device deleted loses its copy when the lists are loaded")
    func copyOfAnEntryDeletedElsewhereGoes() async throws {
        let vault = await makeVaultWithWatch()
        try vault.save(Card.visa)
        vault.showOnWatch(true, entryID: Card.visa.id)

        storage.delete(itemID: Card.visa.id)
        vault.refreshWatchCopies()

        #expect(store.entryIDs().isEmpty)
        #expect(await watchSituation() == .empty)
    }

    // MARK: - Switching off

    @Test("Switching off deletes the watch's key and every copy on the iPhone, and the watch deletes its key")
    func switchingOffRemovesEverything() async throws {
        let vault = await makeVaultWithWatch()
        try vault.save(Card.visa)
        vault.showOnWatch(true, entryID: Card.visa.id)
        let fingerprint = try #require(watch.keys.key).fingerprint

        share.switchOff()

        #expect(share.isOn == false)
        #expect(share.sharedIDs.isEmpty)
        #expect(try store.watchPublicKey() == nil)
        #expect(try store.list() == nil)
        #expect(store.entryIDs().isEmpty)
        #expect(watch.phoneState == .off)
        #expect(share.answer(.entry(id: Card.visa.id, watchKey: fingerprint)) == .off)
        #expect(await watchSituation() == .off)
        #expect(watch.keys.key == nil)
        #expect(share.watchKeyChanged == false)

        // The marks are gone with the copies: switched on again, nothing is shared.
        #expect(await vault.switchOnWatch(password: "secret-12") == .on)
        #expect(share.sharedIDs.isEmpty)
        #expect(await watchSituation() == .empty)
    }

    @Test("Resetting the app removes everything that was kept for the watch")
    func wipeRemovesEverything() async throws {
        let vault = await makeVaultWithWatch()
        try vault.save(Card.visa)
        vault.showOnWatch(true, entryID: Card.visa.id)

        vault.wipe()

        #expect(share.isOn == false)
        #expect(try store.watchPublicKey() == nil)
        #expect(store.entryIDs().isEmpty)
        #expect(await watchSituation() == .off)
    }

    @Test("A device that another one has excluded hands nothing to its watch any more")
    func excludedDeviceSwitchesTheWatchOff() async throws {
        let vault = await makeVaultWithWatch()
        try vault.save(Card.visa)
        vault.showOnWatch(true, entryID: Card.visa.id)
        let tablet = Vault(storage: storage, iterations: 10, syncEnabled: { false }, defaults: freshDefaults("tablet"),
                           device: { DeviceDescription(name: "Tablet", kind: .tablet) })
        _ = await tablet.unlock(password: "secret-12")

        #expect(await tablet.exclude(deviceID: vault.thisDeviceID, .noLongerUsed) == .excluded)

        // Nothing but the watch's question makes the excluded device look.
        #expect(await watchSituation() == .off)
        #expect(vault.state == .excluded)
        #expect(share.isOn == false)
        #expect(store.entryIDs().isEmpty)
    }

    // MARK: - The watch's key

    @Test("A watch that shows up with another key, or with none, gets nothing: the copies are dropped and the watch is off")
    func changedWatchKeyDropsTheCopies() async throws {
        let vault = await makeVaultWithWatch()
        try vault.save(Card.visa)
        vault.showOnWatch(true, entryID: Card.visa.id)

        // The app was installed on the watch anew.
        watch.keys.key = try WatchKey()

        #expect(await watchSituation() == .off)
        #expect(share.isOn == false)
        #expect(share.watchKeyChanged)
        #expect(share.sharedIDs.isEmpty)
        #expect(store.entryIDs().isEmpty)
        #expect(try store.list() == nil)
        #expect(watch.phoneState == .off)

        #expect(await vault.switchOnWatch(password: "secret-12") == .on)
        #expect(share.watchKeyChanged == false)
        vault.showOnWatch(true, entryID: Card.visa.id)
        watch.keys.key = nil
        #expect(await watchSituation() == .off)
        #expect(share.isOn == false)
        #expect(store.entryIDs().isEmpty)
    }

    @Test("The watch refuses a copy that was sealed as another entry, as the list, to another key or for another fingerprint")
    func watchRefusesCopiesMadeForSomethingElse() async throws {
        let key = try WatchKey()
        let other = try WatchKey()
        let visa = try JSONEncoder().encode(WatchEntry(Card.visa))
        let id = Card.visa.id
        let phone = CannedPhone()
        let keys = LoopbackWatch.Keys()
        keys.key = key
        let client = WatchClient(keys: keys, phone: phone)
        await client.setLookedAt(true)

        phone.entry = try WatchCopy(sealing: visa, as: .entry(id: id), for: key.publicKey)
        #expect(await client.entry(id: id) == WatchEntry(Card.visa))

        // Handed out for another request than the one it was made for.
        #expect(await client.entry(id: Card.mastercard.id) == nil)
        phone.entry = try WatchCopy(sealing: visa, as: .entry(id: Card.mastercard.id), for: key.publicKey)
        #expect(await client.entry(id: id) == nil)
        phone.entry = try WatchCopy(sealing: visa, as: .list, for: key.publicKey)
        #expect(await client.entry(id: id) == nil)
        phone.entry = try WatchCopy(sealing: visa, as: .entry(id: id), for: other.publicKey)
        #expect(await client.entry(id: id) == nil)

        // Sealed to the right key, but for the fingerprint of another one.
        var sender = try HPKE.Sender(
            recipientKey: try XWingMLKEM768X25519.PublicKey(rawRepresentation: key.publicKey),
            ciphersuite: .XWingMLKEM768X25519_SHA256_AES_GCM_256,
            info: WatchCopy.info(.entry(id: id), keyFingerprint: other.fingerprint))
        let sealed = try sender.seal(visa)
        let parts = ["encapsulatedKey": sender.encapsulatedKey, "sealed": sealed]
        phone.entry = try JSONDecoder().decode(WatchCopy.self, from: try JSONEncoder().encode(parts))
        #expect(await client.entry(id: id) == nil)

        // An entry sealed as the list is not taken for a list.
        phone.list = try WatchCopy(sealing: try JSONEncoder().encode([WatchEntry(Card.visa).listItem]), as: .entry(id: id), for: key.publicKey)
        await client.refresh()
        #expect(client.situation == .empty)
    }

    // MARK: - Reach

    @Test("Without the iPhone in reach the watch shows nothing, and it forgets what it read when it is no longer looked at")
    func watchNeedsThePhoneInReach() async throws {
        let vault = await makeVaultWithWatch()
        try vault.save(Card.visa)
        vault.showOnWatch(true, entryID: Card.visa.id)
        #expect(await watchSituation() == .list([item(.visa)]))

        await watch.client.setLookedAt(false)
        #expect(watch.client.situation == .loading)
        #expect(await watch.client.entry(id: Card.visa.id) == nil)

        watch.obstacle = .notInReach
        #expect(await watchSituation() == .unreachable)
        #expect(await watch.client.entry(id: Card.visa.id) == nil)

        // The iPhone has told the watch that it is off, and cannot be asked now.
        watch.obstacle = nil
        share.switchOff()
        watch.obstacle = .notInReach
        #expect(await watchSituation() == .off)
    }
}

/// An iPhone that answers with whatever it was given, whatever it is asked.
@MainActor
private final class CannedPhone: PhoneLink {
    var list: WatchCopy?
    var entry: WatchCopy?
    let isStarted = true
    let isReachable = true
    let phoneState: PhoneState? = nil

    func ask(_ request: WatchRequest) async -> PhoneReply? {
        switch request {
            case .list: list.map(PhoneReply.list) ?? .nothing
            case .entry: entry.map(PhoneReply.entry) ?? .nothing
        }
    }
}
