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

    @Test("The watch is given a card's PIN, and the iPhone keeps it only sealed")
    func pinTravelsSealed() async throws {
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
            id: "pin-card", title: "Giro", holder: "Kim", number: "4242 4242 4242 4242", expiry: "03/31", securityCode: "123", pin: "9731")))
        let copy = try #require(try store.entry(id: card.id))
        #expect(copy.sealed.range(of: Data("9731".utf8)) == nil)
    }

    @Test("The watch covers the middle of a card number until it is tapped", arguments: [
        ("4242 4242 4242 4242", "4242 **** **** 4242"),
        ("3782 822463 10005", "3782 ****** *0005"),
        ("6200 0000 0000 0000 003", "6200 **** **** ***0 003"),
        ("4222 2222 2222", "4222 **** 2222"),
        ("4222 2222 222", "**** ***2 222"),
        ("1234 5", "*234 5"),
        ("1234", "1234"),
        ("", ""),
    ])
    func middleOfTheNumberIsCovered(number: String, masked: String) {
        let card = WatchCard(id: "c", title: "", holder: "", number: number, expiry: "", securityCode: "", pin: "")
        #expect(card.maskedNumber == masked)
    }

    @Test("Only one covered value of a card is uncovered at a time, and a second tap covers it again")
    func oneValueIsUncoveredAtATime() {
        var uncovered = WatchCardSecret.number.tapped(whileUncovered: nil)
        #expect(uncovered == .number)
        uncovered = WatchCardSecret.pin.tapped(whileUncovered: uncovered)
        #expect(uncovered == .pin)
        uncovered = WatchCardSecret.securityCode.tapped(whileUncovered: uncovered)
        #expect(uncovered == .securityCode)
        #expect(WatchCardSecret.securityCode.tapped(whileUncovered: uncovered) == nil)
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

    /// Another device that replaces the password, the key and the secret because a third one is lost.
    private func replaceTheKeyElsewhere() async {
        let tablet = Vault(storage: storage, iterations: 10, syncEnabled: { false }, defaults: freshDefaults("tablet"),
                           device: { DeviceDescription(name: "Tablet", kind: .tablet) })
        _ = await tablet.unlock(password: "secret-12")
        #expect(await tablet.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
    }

    private func expectNothingIsLeftForTheWatch() async {
        #expect(await watchSituation() == .off)
        #expect(share.isOn == false)
        #expect((try? store.watchPublicKey()) == nil)
        #expect(store.entryIDs().isEmpty)
        #expect(watch.keys.key == nil)
    }

    @Test("A key that another device replaced ends the watch, whether the vault is locked or open at that time", arguments: [true, false])
    func replacedKeySwitchesTheWatchOff(isLocked: Bool) async throws {
        let vault = await makeVaultWithWatch()
        try vault.save(Card.visa)
        vault.showOnWatch(true, entryID: Card.visa.id)
        if isLocked {
            vault.lock()
        }

        await replaceTheKeyElsewhere()

        await expectNothingIsLeftForTheWatch()
        #expect(vault.state == .locked)
        #expect(vault.passwordChangedElsewhere)
    }

    @Test("A replacement that the new password is the first to come upon ends the watch as well")
    func replacementFoundWhileUnlockingSwitchesTheWatchOff() async throws {
        let vault = await makeVaultWithWatch()
        try vault.save(Card.visa)
        vault.showOnWatch(true, entryID: Card.visa.id)
        vault.lock()
        await replaceTheKeyElsewhere()

        #expect(await vault.unlock(password: "secret-34"))

        await expectNothingIsLeftForTheWatch()
    }

    @Test("A vault deleted on another device ends the watch while this one is locked")
    func vaultDeletedElsewhereSwitchesTheWatchOff() async throws {
        let vault = await makeVaultWithWatch()
        try vault.save(Card.visa)
        vault.showOnWatch(true, entryID: Card.visa.id)
        vault.lock()
        storage.keyRecordIDs().forEach(storage.deleteRecord)

        await expectNothingIsLeftForTheWatch()
    }

    @Test("A vault deleted while the app was not running ends the watch when the watch wakes the app")
    func vaultDeletedBeforeTheLaunchSwitchesTheWatchOff() async throws {
        let vault = await makeVaultWithWatch()
        try vault.save(Card.visa)
        vault.showOnWatch(true, entryID: Card.visa.id)
        storage.keyRecordIDs().forEach(storage.deleteRecord)

        let relaunched = makeVault()

        #expect(relaunched.state == .setupRequired)
        await expectNothingIsLeftForTheWatch()
    }

    @Test("While it cannot be read whether this device was excluded, the watch gets nothing and nothing is deleted")
    func unreadableExclusionIsNotTakenForNone() async throws {
        let vault = await makeVaultWithWatch()
        try vault.save(Card.visa)
        vault.showOnWatch(true, entryID: Card.visa.id)
        vault.lock()
        let note = VaultItemKind.revocation.key(for: vault.thisDeviceID)
        // Not what the note is read as, so reading it fails with something else than "not found".
        try manager.genericItems.saveItem(item: "?", key: note, synchronize: false)

        #expect(await watchSituation() == .phoneLocked)
        #expect(await watch.client.entry(id: Card.visa.id) == nil)
        #expect(vault.state == .locked)
        #expect(share.isOn)
        #expect(watch.keys.key != nil)

        try manager.genericItems.deleteItem(key: note)
        #expect(await watchSituation() == .list([item(.visa)]))
    }

    @Test("An iPhone that cannot read what it keeps for the watch says so, and the watch keeps its key")
    func unreadableKeychainIsNotOff() async throws {
        let vault = await makeVaultWithWatch()
        try KeychainManager(serviceName: "WatchTests.watch", accessGroup: nil).genericItems
            .saveItem(item: "?", key: "watchKey", accessLevel: .afterFirstUnlockThisDeviceOnly, synchronize: false)

        #expect(await watchSituation() == .phoneLocked)
        #expect(watch.keys.key != nil)
        #expect(vault.state == .unlocked)
    }

    // MARK: - Switching on takes a while

    @Test("A vault that was locked, deleted or shut out while the watch was asked for its key does not switch it on",
          arguments: ["locked", "wiped", "excluded"])
    func switchingOnStopsWhenTheVaultShuts(event: String) async throws {
        let slowWatch = SlowWatch(watch)
        share = WatchShare(store: store, link: slowWatch)
        let vault = makeVault()
        _ = await vault.createPassword("secret-12")
        slowWatch.whileAsked = { [storage] in
            switch event {
                case "locked": vault.lock()
                case "wiped": vault.wipe()
                default: try? storage.revoke(deviceID: vault.thisDeviceID, at: .now, sync: false)
            }
        }

        #expect(await vault.switchOnWatch(password: "secret-12") == .failed)

        #expect(vault.state != .unlocked)
        await expectNothingIsLeftForTheWatch()
    }

    @Test("A watch that asks before the iPhone has stored its key is not told that it is off, and keeps the key")
    func watchAsksWhileItIsSwitchedOn() async throws {
        let slowWatch = SlowWatch(watch)
        share = WatchShare(store: store, link: slowWatch)
        let vault = makeVault()
        _ = await vault.createPassword("secret-12")
        slowWatch.whileAsked = { [watch] in
            await watch.client.setLookedAt(true)
            #expect(watch.keys.key != nil)
        }

        #expect(await vault.switchOnWatch(password: "secret-12") == .on)

        #expect(await watchSituation() == .empty)
        #expect(share.isOn)
    }

    @Test("An \"off\" that was sent before the iPhone asked for the key does not cost the watch that key")
    func lateOffKeepsTheKey() async throws {
        let phone = CannedPhone()
        let keys = LoopbackWatch.Keys()
        keys.key = try WatchKey()
        let client = WatchClient(keys: keys, phone: phone)
        phone.answer = {
            _ = client.answer(.publicKey)
            return .off
        }
        await client.setLookedAt(true)
        #expect(client.situation == .off)
        #expect(keys.key != nil)

        phone.answer = { .off }
        await client.refresh()
        #expect(keys.key == nil)
    }

    // MARK: - Started on a locked iPhone

    /// The keychain of a locked iPhone names none of the vault's items. An empty one stands for that here.
    private final class Lock {
        var isUnlocked = false
    }

    private func makeVaultOfLockedPhone(_ lock: Lock) -> Vault {
        let locked = KeychainAccessor(
            keychainManager: manager, biometricKeys: storage.biometricKeys, failedAttempts: storage.failedAttempts,
            secret: storage.secret, deviceKey: storage.deviceKey, isReadable: { lock.isUnlocked })
        return Vault(storage: locked, iterations: 10, syncEnabled: { false }, defaults: defaults, watch: share)
    }

    @Test("Started on a locked iPhone, the vault counts as locked and no second one can be made")
    func startOnALockedPhone() async throws {
        let lock = Lock()
        let vault = makeVaultOfLockedPhone(lock)
        #expect(vault.state == .locked)
        #expect(AppScreen(state: vault.state, stage: AppStage(launchingInto: vault.state), sheet: vault.recoverySheet) == .lock)
        #expect(await vault.createPassword("secret-99") == false)
        vault.catchUpWithLaunch()
        #expect(vault.state == .locked)
        #expect(storage.vaultRecords().isEmpty)

        _ = await makeVault().createPassword("secret-12")
        lock.isUnlocked = true
        vault.catchUpWithLaunch()

        #expect(vault.state == .locked)
        #expect(vault.awaitsFirstUnlockHere == false)
        #expect(vault.canUnlockWithBiometrics == storage.biometricKeys.hasKeys)
        #expect(await vault.createPassword("secret-99") == false)
        #expect(storage.vaultRecords().count == 1)
        #expect(await vault.unlock(password: "secret-12"))
    }

    @Test("Started on a locked iPhone without a vault, the setup comes once the keychain can be read")
    func startOnALockedPhoneWithoutAVault() async {
        let lock = Lock()
        let vault = makeVaultOfLockedPhone(lock)
        #expect(vault.state == .locked)

        lock.isUnlocked = true
        vault.catchUpWithLaunch()
        #expect(vault.state == .setupRequired)

        // Locked again during the setup.
        lock.isUnlocked = false
        #expect(await vault.createPassword("secret-12") == false)
        #expect(vault.state == .locked)
        lock.isUnlocked = true
        vault.catchUpWithLaunch()
        #expect(await vault.createPassword("secret-12"))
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

    @Test("A connection that did not start is explained, and trying again starts it")
    func connectionThatDidNotStart() async {
        let phone = CannedPhone()
        phone.connection = .starting
        let client = WatchClient(keys: LoopbackWatch.Keys(), phone: phone)
        await client.setLookedAt(true)
        #expect(client.situation == .loading)

        phone.connection = .failed
        await client.refresh()
        #expect(client.situation == .notConnected)

        await client.retry()
        #expect(client.situation == .empty)
    }
}

/// The watch, with something happening between the iPhone's question for its key and the arrival of the key.
@MainActor
private final class SlowWatch: WatchLink {
    private let watch: LoopbackWatch
    var whileAsked: () async -> Void = {}

    init(_ watch: LoopbackWatch) {
        self.watch = watch
    }

    var isSupported: Bool { watch.isSupported }
    var obstacle: WatchLinkObstacle? { watch.obstacle }
    var answer: ((WatchRequest) -> PhoneReply?)? {
        get { watch.answer }
        set { watch.answer = newValue }
    }

    func askWatch(_ request: PhoneRequest) async -> WatchReply? {
        let reply = await watch.askWatch(request)
        await whileAsked()
        return reply
    }

    func publish(_ state: PhoneState) {
        watch.publish(state)
    }
}

/// An iPhone that answers with whatever it was given, whatever it is asked.
@MainActor
private final class CannedPhone: PhoneLink {
    var list: WatchCopy?
    var entry: WatchCopy?
    /// Says something else than what was asked for.
    var answer: (() -> PhoneReply)?
    var connection = PhoneConnection.up
    let isReachable = true
    let phoneState: PhoneState? = nil

    func connect() {
        connection = .up
    }

    func ask(_ request: WatchRequest) async -> PhoneReply? {
        if let answer { return answer() }
        return switch request {
            case .list: list.map(PhoneReply.list) ?? .nothing
            case .entry: entry.map(PhoneReply.entry) ?? .nothing
        }
    }
}
