# CardSafe security white paper

This paper describes CardSafe 0.2.0 at commit `d3e5e92`, December 2026. A German version is in [whitepaper.de.md](whitepaper.de.md).

## Summary

CardSafe stores payment cards and secure notes on iPhone and iPad. It encrypts every entry with a random data key and encrypts that key with a key derived from two things: the app password and the vault key, a random secret that never reaches iCloud. The results are stored in the Apple keychain. If you turn on sync, iCloud Keychain carries them to your other devices. You carry the vault key across yourself, by scanning a QR code or typing 24 words. CardSafe has no server and no account of its own.

These limits matter most when you decide whether to trust the app:

- Every device that syncs the keychain of your Apple Account can read, change and delete the encrypted items. Excluding a device in CardSafe does not change that.
- Excluding an unknown device protects only what you save or change afterwards.
- Whoever has the encrypted items and the vault key can guess passwords without a limit on attempts. Everything then depends on the strength of your app password. Every device that ever opened your CardSafe has the vault key, and so does anyone who finds your recovery sheet.
- The vault key stays the same when you exclude a device.
- If you lose every device and have no recovery sheet, your entries are lost, even if you know the password.
- Nobody outside the project has audited the app.

The section [Limits and open risks](#limits-and-open-risks) has the full list.

## What CardSafe is and is not

CardSafe stores data you want to look up, such as card numbers, CVVs, PINs, identity numbers and recovery keys. It does not make payments or fill in forms. The app's code contains no network requests of its own. Data leaves the device only through Apple's services, that is iCloud Keychain, the iCloud key-value store for the sync setting, and device backups.

There is no recovery path for a forgotten password. **Forgot password?** deletes the vault. If sync is on, it deletes the vault on all devices. The recovery sheet does not replace the password. It only replaces a device that still has the vault key.

In this paper, "vault" means the data key together with all entries sealed with it. "Sealed" means encrypted and protected against undetected changes.

## Threat model

CardSafe is built against three attackers. The first has your unlocked phone but not the app password. The second has copied the encrypted items, for example from a backup. The third holds a device you have excluded, knows the old password and the old data key, and can read, write and delete every synced item.

CardSafe does not defend against a compromised operating system, a modified copy of the app on your own device, or someone who watches you type the password. It relies on iOS, the Secure Enclave, Apple's cryptographic libraries and iCloud Keychain to work as documented.

| Situation | Outcome |
| --- | --- |
| A stranger opens CardSafe on your unlocked phone | They see the lock screen. After five wrong passwords, they have to wait. |
| A stranger also knows your device passcode | They can delete the whole vault through **Forgot password?**, but cannot read it without the app password or a biometric match. |
| Someone copies the synced items but does not have the vault key | They cannot try any password, not even the right one. They would also have to guess 256 random bits. |
| Someone copies the items and has the vault key, for example from the recovery sheet | They can guess the app password offline, at 600,000 PBKDF2 iterations per guess. |
| Your Apple Account password is stolen | Apple states that iCloud Keychain contents stay protected in this case [19]. If the attacker still gets a device into the sync group, that device lacks the vault key, and the app there does not even ask for the password. |
| Someone knows the app password and has a device in your sync group | They can read everything until you replace the key. |
| You exclude that device as unknown | The device still knows the vault key. Unless its holder guesses the new password, it can read nothing that your updated devices save afterwards. It can still delete, disrupt and, within the limits below, insert. |

## Data at rest

### Two layers of keys

CardSafe generates the data key with CryptoKit as a random 256-bit key [9]. The data key seals the entries. The app password and the vault key only produce the key that wraps the data key. NIST SP 800-132 describes the arrangement of a data key and a wrapping key as option 2a in section 5.4 [2]. The vault key is CardSafe's addition.

The vault key is 256 random bits that CryptoKit generates when the vault is created [9]. PBKDF2 stretches only the password, as before. Its output and the vault key then go through HKDF together [6], and only that output wraps the data key. The key record holds an identifier of the vault key, the first 8 bytes of a SHA-256 value over it. It reveals nothing about the vault key and only tells a device whether its own fits this record.

A password change therefore writes a new key record and keeps the data key. Someone who kept an old copy of the key record and knows the old password still has the current data key. Only the exclusion of an unknown device replaces it.

| Purpose | Method and parameters |
| --- | --- |
| Stretching the password | PBKDF2 with HMAC-SHA-256, 600,000 iterations, 16-byte random salt, 32-byte output |
| Vault key | 256 random bits, only in this device's keychain |
| Wrapping key | HKDF-SHA-256 over the PBKDF2 output followed by the vault key, with its own `info` string, 32-byte output |
| Wrapping the data key | AES-256-GCM. The ids of this key and of the keys it replaced, and the identifier of the vault key, are authenticated. |
| Entries and device records | AES-256-GCM with the data key. The item id is authenticated. |
| Signing keys for a handover | HKDF-SHA-256 from the data key, with a separate `info` string for each scheme, 32-byte output |
| Handover signature | Ed25519 and ML-DSA-87 together. A handover is valid only if both signatures are. |

AES-GCM encrypts and detects changes in one step [1]. Because the item id is authenticated, a ciphertext moved to another entry's place does not open. GCM requires a fresh nonce for every operation under the same key. CryptoKit generates a random one when the caller passes none [8], and CardSafe passes none. For random nonces, NIST allows at most 2^32 operations per key [1, section 8.3]. The app does not count them.

### How the parameters compare with recommendations

RFC 8018 and SP 800-132 both name 1,000 PBKDF2 iterations as a minimum [2, 3]. OWASP currently recommends 600,000 for HMAC-SHA-256, which is the value CardSafe uses [4]. OWASP's first choice, however, is Argon2id, which also has a configurable memory cost. PBKDF2 has none.

The salt has 128 bits, the minimum in SP 800-132 [2], and comes from Swift's system random number generator [10]. The iteration count is stored in the key record. If a later version raises the default, an existing record keeps its old count until you change the password or replace the key.

### What stays readable without a key

CardSafe seals card data, notes and device names. Whoever reads the keychain items can still see some metadata without the password: the number, kind and approximate length of entries, the salts and iteration counts, key ids, the vault key identifier and public keys, and the dates of key replacements and exclusions.

### Keychain settings

The items use the accessibility class `whenUnlocked`. The system releases them only while the device is unlocked, and they move to a new device through encrypted backups [12]. Backups are therefore one way to obtain the ciphertext. The vault key, in contrast, uses the class `whenUnlockedThisDeviceOnly` and is not synced. According to Apple, such items do not move to another device, not even through a backup [13]. iOS lets only apps from the same developer share keychain items [11]. CardSafe's only external dependency is the package KeychainManager 3.4.0, which wraps the keychain calls, including those for the copy behind Face ID or Touch ID.

## Unlocking

### The vault key on a new device

A device that received the vault only through iCloud cannot open it. Instead of the password field, the lock screen says that the vault key is missing. You bring it in one of two ways:

- A device on which CardSafe is open shows it under **Add another device**, as a QR code and as 24 words. The new device scans the code with its camera.
- The recovery sheet shows the same on paper or as a PDF. You scan it or type the words.

The app shows the vault key only while unlocked and only after you confirm with Face ID, Touch ID, the device passcode or, failing those, the app password. The QR code contains the 24 words and nothing else.

The words come from the English BIP-39 list of 2048 words [24]. Each word stands for 11 bits. 24 words carry the 256 bits of the vault key and 8 checksum bits, the first byte of its SHA-256 value. CardSafe takes only this way of writing from BIP-39. The words are the vault key itself, and nothing further is derived from them. A wrong word or a wrong order fails the checksum before the app tries anything on the vault. The first four letters identify every word, and the entry field completes the rest.

A device accepts only a vault key for which it finds a key record. After that it asks for the password as usual. While the vault key is missing, the app checks no password and therefore counts no failed attempt.

### The recovery sheet

At the end of setup, the app offers the recovery sheet. Later it is in the settings. It contains the QR code, the 24 numbered words, the date and short instructions. You can print it or save it as a PDF. The app itself writes the vault key to no file in the process. The PDF is built in memory and goes only where you send it through the share sheet.

The app then asks for three randomly chosen words of the sheet, for example words 7, 15 and 22. Nothing can be pasted into these fields, and the words are not visible meanwhile. Only when all three are right does the sheet count as kept on this device. You can skip the step. The overview then reminds you until you catch up. The check only shows that you could look the words up somewhere. It cannot tell whether the sheet is in a safe place.

Whoever finds the sheet also needs the synced items and your app password.

### Password

A new password needs at least eight characters. CardSafe estimates its strength from its length, its character types and a few common patterns. The estimate is rough. CardSafe accepts a password it rates as weak only after you confirm that it is easy to guess.

NIST SP 800-63B-4 is stricter. It requires 15 characters where a password is the only factor, and a comparison with a list of common and compromised passwords [5]. That document addresses logins to online services, so it does not apply here directly. An attacker with a copy of the vault faces no attempt limit at all, though. Choose a passphrase of several random words.

### Attempt limit

The first four wrong passwords in a row cost nothing. The fifth causes a wait of 1 minute, the sixth 5 minutes, the seventh 15 minutes, and every further one 60 minutes. During the wait, the app refuses the right password too.

The app measures the wait with a clock that starts with the device and keeps running during sleep [18]. Changing the date in the settings does not shorten the wait. A restart begins the current wait again. The counter is a keychain item that does not move to another device [13].

The limit covers only the password field on the lock screen. Entering the vault key has no limit, because 256 random bits cannot be guessed. The prompt for the current password before a password change has no limit, but it appears only in an unlocked app.

### Face ID and Touch ID

If biometric unlock is on, CardSafe keeps a second copy of the data key in the keychain. This copy stays on the device [13]. It is the data key itself, so biometric unlock needs neither the password nor the vault key. It carries the flag `biometryCurrentSet`, so the system invalidates it when someone adds or removes a finger or enrolls Face ID again [15]. The Secure Enclave evaluates the condition [11]. The device passcode does not open this copy.

Apple gives the chance that a random person passes as less than 1 in 1,000,000 for Face ID and less than 1 in 50,000 for Touch ID. The chance is higher for twins, for siblings who look alike and for children under 13 [16]. You can turn biometric unlock off in the settings.

### While the app is open

The data key is in memory while the vault is unlocked. The app blurs its content when it is not in the foreground. The automatic lock has a delay from zero to five minutes, with five seconds as the default. CardSafe checks this delay when you return to the app. Until then the key can stay in the memory of the suspended app, even with the setting **Immediately**.

Showing or copying a CVV, a PIN or the content of a note requires Face ID, Touch ID or the device passcode [17]. Editing an entry requires the same. The full card number needs no extra confirmation. On a device without a passcode, these confirmations are skipped. Copied values stay on the device and expire after 60 seconds.

## Sync and the role of Apple

Sync is off at first. When you turn it on, CardSafe marks its items as synchronizable, and iCloud Keychain distributes them. A device that finds synced items when it unlocks the vault turns the setting on by itself. According to Apple, these items are end-to-end encrypted, so Apple cannot read them [19]. CardSafe's own encryption is a second layer under that.

A new device joins the sync group when an existing device approves it or through iCloud Keychain recovery [20]. For accounts with two-factor authentication, recovery uses a device passcode [21], and Apple limits it to ten attempts [22]. The security of the Apple Account and of the device passcodes therefore decides who receives the encrypted items.

Changing or deleting a synced item affects all copies [14]. CardSafe cannot take this ability away from a single device. When you turn sync off, the app keeps the items on that device and removes them from iCloud, and thereby from the other devices.

While the app is in the foreground, it looks for changes every five seconds. A device that is offline, or on which nobody opens CardSafe, learns nothing.

## Devices and exclusion

Each device that has opened the vault with the vault key and the password writes a sealed device record with its name, its type, and the times it was added and last seen. The other devices show a notice about a new one. A modified app could read the items without registering.

You can exclude a device in two ways. Both need sync, because the exclusion reaches the device through iCloud.

**It's mine, but retired** takes the device off the list. When the app on that device finds the note, it locks and deletes its biometric copy. The password and the data key stay the same. With the password, the device comes back as a new entry. This choice gives no protection against someone who knows the password.

**I don't know this device** replaces the password and the data key. The vault key stays the same. Your other devices therefore need only the new password, and your recovery sheet remains valid.

### How a key is replaced

```mermaid
sequenceDiagram
    participant A as Your device
    participant K as Synced keychain
    participant B as Your second device
    participant X as Excluded device
    A->>A: Derive wrapping key from new password and vault key
    A->>A: Generate new data key
    A->>K: Old data key, sealed with the new one
    A->>K: New key record with signed handover
    A->>A: Move the pin to the new key
    A->>K: Delete all other key records
    A->>K: Seal entries again with the new key
    A->>K: Exclusion note for X
    K->>B: Handover, checked against the pin
    B->>B: Move the pin, lock, ask for new password
    K->>X: Exclusion note
    X->>X: The unmodified app locks
```

Two mechanisms keep your devices on the right key.

**The pin.** Each device remembers the one key it writes with, as the key's id and public key. It takes the pin from the vault it creates or from the first vault that the password opens. If a password later opens only a vault with another key, the device refuses it.

**The handover.** The replacing device signs the statement "key A is followed by key B" with a key derived from A. The derivation is HKDF [6]. The device signs twice, with Ed25519 [7] and with ML-DSA-87 [23], and a handover is valid only if both signatures are. ML-DSA is the signature scheme that NIST standardized to withstand a quantum computer. Ed25519 stays alongside it because it has been studied for longer. A handover therefore takes several kilobytes. Other devices can check it while locked, because the public key in the pin is enough. The pin moves only along valid handovers. A device on key B no longer accepts handovers signed with A.

The holder of the old key can also sign a handover away from A. If a device finds two different successors, it does not choose. It stays locked and offers **Adopt the new CardSafe**. It shows the same offer when it finds a vault without a connection to its own. Agree only if you reset CardSafe or replaced the key yourself. Then type only the new password. A vault planted by an attacker who does not know the new password does not open with it.

If the replacement is interrupted, either nothing has changed or the next unlock finishes it. No entries are lost, because the old data key is stored under the new one first.

### The 30-day period

A device that was offline may still save entries with the old key. For 30 days, your devices accept these entries and seal them again with the new key. The start date is authenticated and cannot be moved. Entries that arrive later are skipped. The holder of the old key can use the same period.

## Limits and open risks

**Apple Account and sync**

1. Every device in the sync group can read, write and delete the encrypted items. An excluded device can delete the vault, damage records and so lock your devices out. Remove the device from your Apple Account and change that password. CardSafe keeps no backup of its own.
2. An excluded device still receives the new key record. Because it knows the vault key, it can guess the new password offline. A weak new password undoes the exclusion.

**Exclusion**

3. Exclusion works only forwards. What the device could read before remains known to its holder. If they had card details, block the cards.
4. The note that locks an excluded device is unencrypted and unsigned. The unmodified app obeys it. A modified app ignores it, and anyone who can write to the keychain can forge or delete it.
5. A device that has not yet seen the replacement can be misled. An attacker can put the old key record back or sign a false handover and remove the genuine one. If you type the old password on such a device, it writes entries that the attacker can read.
6. The same applies to a device without a pin, for example after a reset or a reinstall. It trusts the first vault that the password opens.
7. For 30 days, the holder of the old key can insert entries, and overwrite existing ones, and your devices take them over. The device's own clock decides when the period ends.
8. If two devices replace the key at the same time, the vault can split. Each device then accepts only its own key, and you have to choose one. Entries sealed only with the other key may stay unreadable.

**Integrity**

9. CardSafe does not detect that an entry was deleted or replaced by an older version of itself.
10. The iteration count in a key record is read before anything can authenticate it. A manipulated record with an extreme value can make unlocking very slow or crash the app.

**Password and device**

11. Everything rests on the app password, the Apple Account and the device passcode.
12. A normal password change does not replace the data key. If someone may know your password, exclude the device as unknown instead.
13. Someone with your unlocked device and its passcode can delete the vault without the app password.

**Vault key**

14. The vault key is never replaced, not even when a device is excluded. Every device that ever opened your CardSafe still knows it, and so does anyone who photographed the QR code or copied the sheet. Against them, only the app password helps. A new vault key would have to be carried to each of your devices by hand, and a device without it would be locked out. That is why the app does not change it.
15. Without a device that has the vault key and without a recovery sheet, the vault can no longer be opened, not even with the right password and all items from iCloud. Restoring a backup onto a different device does not bring the vault key along [13].
16. The vault key is stored in the device's keychain without further encryption by CardSafe. Whoever can read the keychain of an unlocked device has it. On the sheet it is in plain text. If you copy the words, they stay on this device's clipboard for up to 60 seconds.
17. Two devices that each set up a vault of their own have different vault keys. The same password no longer merges them.
18. The app reads the vault key identifier in a key record before anything can authenticate it. Whoever changes it makes a device ask for the vault key although it has it. They cannot read anything that way.

**Verification**

19. No external audit has taken place. The handover protocol was designed for this app and has not been formally analysed.

## How it was tested

The project has 136 unit tests, which all passed for this paper on an iPhone simulator with Xcode 27.3. There are also 44 user interface tests, which were not run for this paper.

Of the unit tests, 22 deal with the vault key. Among other things they check that a second device without it opens nothing with any password, that the key record and the right password yield no data key without it, and that the words reproduce the examples published for BIP-39.

Of the unit tests, 36 deal with key replacement. Many of them model an attacker who holds the old password and the old data key and changes stored items at will. Eight scripted attack sequences check that this attacker cannot read anything saved by a device that uses the new key. Other tests stop the replacement at four points and check that no entry is lost.

The tests leave these gaps:

- No automated test syncs two real devices through iCloud. The tests simulate several devices on one shared keychain, without the delays and conflicts of iCloud.
- The simulator does not enforce the biometric protection of the key copy.
- Scanning the QR code with the camera was not tested. The simulator has no camera, and the tests type the words.
- No automated test covers VoiceOver, large text or the reduced motion setting.
- The unit tests for the vault use 10 PBKDF2 iterations to save time.

## References

Sources 1 to 23 were opened and checked on 24 December 2026, source 24 on 27 December 2026.

1. NIST, SP 800-38D, *Recommendation for Block Cipher Modes of Operation: Galois/Counter Mode (GCM) and GMAC*, 2007. <https://csrc.nist.gov/pubs/sp/800/38/d/final>
2. NIST, SP 800-132, *Recommendation for Password-Based Key Derivation, Part 1: Storage Applications*, 2010. <https://csrc.nist.gov/pubs/sp/800/132/final>
3. IETF, RFC 8018, *PKCS #5: Password-Based Cryptography Specification Version 2.1*, 2017. <https://www.rfc-editor.org/rfc/rfc8018.html>
4. OWASP, *Password Storage Cheat Sheet*. <https://cheatsheetseries.owasp.org/cheatsheets/Password_Storage_Cheat_Sheet.html>
5. NIST, SP 800-63B-4, *Digital Identity Guidelines: Authentication and Authenticator Management*, 2025. <https://pages.nist.gov/800-63-4/sp800-63b.html>
6. IETF, RFC 5869, *HMAC-based Extract-and-Expand Key Derivation Function (HKDF)*, 2010. <https://www.rfc-editor.org/rfc/rfc5869.html>
7. IRTF, RFC 8032, *Edwards-Curve Digital Signature Algorithm (EdDSA)*, 2017. <https://www.rfc-editor.org/rfc/rfc8032.html>
8. Apple Developer Documentation, CryptoKit, *AES.GCM seal(_:using:nonce:authenticating:)*. <https://developer.apple.com/documentation/cryptokit/aes/gcm/seal(_:using:nonce:authenticating:)>
9. Apple Developer Documentation, CryptoKit, *SymmetricKey init(size:)*. <https://developer.apple.com/documentation/cryptokit/symmetrickey/init(size:)>
10. Apple Developer Documentation, Swift, *SystemRandomNumberGenerator*. <https://developer.apple.com/documentation/swift/systemrandomnumbergenerator>
11. Apple Platform Security, *Keychain data protection*, 2024. <https://support.apple.com/guide/security/keychain-data-protection-secb0694df1a/web>
12. Apple Developer Documentation, Security, *kSecAttrAccessibleWhenUnlocked*. <https://developer.apple.com/documentation/security/ksecattraccessiblewhenunlocked>
13. Apple Developer Documentation, Security, *kSecAttrAccessibleWhenUnlockedThisDeviceOnly*. <https://developer.apple.com/documentation/security/ksecattraccessiblewhenunlockedthisdeviceonly>
14. Apple Developer Documentation, Security, *kSecAttrSynchronizable*. <https://developer.apple.com/documentation/security/ksecattrsynchronizable>
15. Apple Developer Documentation, Security, *SecAccessControlCreateFlags.biometryCurrentSet*. <https://developer.apple.com/documentation/security/secaccesscontrolcreateflags/biometrycurrentset>
16. Apple Platform Security, *Optic ID, Face ID, Touch ID, passcodes, and passwords*, 2024. <https://support.apple.com/guide/security/sec9479035f1/web>
17. Apple Developer Documentation, LocalAuthentication, *LAPolicy.deviceOwnerAuthentication*. <https://developer.apple.com/documentation/localauthentication/lapolicy/deviceownerauthentication>
18. Apple Developer Documentation, Kernel, *mach_continuous_time*. <https://developer.apple.com/documentation/kernel/1646199-mach_continuous_time>
19. Apple Platform Security, *iCloud Keychain security overview*, 2024. <https://support.apple.com/guide/security/icloud-keychain-security-overview-sec1c89c6f3b/web>
20. Apple Platform Security, *Secure keychain syncing*, 2024. <https://support.apple.com/guide/security/secure-keychain-syncing-sec0a319b35f/web>
21. Apple Platform Security, *Secure iCloud Keychain recovery*, 2022. <https://support.apple.com/guide/security/secure-icloud-keychain-recovery-secdeb202947/web>
22. Apple Platform Security, *Escrow security for iCloud Keychain*, 2024. <https://support.apple.com/guide/security/escrow-security-for-icloud-keychain-sec3e341e75d/web>
23. NIST, *FIPS 204: Module-Lattice-Based Digital Signature Standard*, 2024. <https://csrc.nist.gov/pubs/fips/204/final>
24. Bitcoin Improvement Proposals, BIP-39, English word list. <https://raw.githubusercontent.com/bitcoin/bips/master/bip-0039/english.txt>
