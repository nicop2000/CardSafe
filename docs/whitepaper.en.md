# CardSafe security white paper

This paper describes CardSafe 0.2.0 at commit `d3e5e92`, December 2026. A German version is in [whitepaper.de.md](whitepaper.de.md).

## Summary

CardSafe stores payment cards and secure notes on iPhone and iPad. It encrypts every entry with a random data key and encrypts that key with a key derived from two things: the app password and the vault key, a random secret that never reaches iCloud. The results are stored in the Apple keychain. If you turn on sync, iCloud Keychain carries them to your other devices. You carry the vault key across yourself, by scanning a QR code or typing 24 words. When you exclude an unknown device, the app replaces the password, the data key and the vault key. It sends the new vault key to your remaining devices encrypted, to each with that device's own public key. CardSafe has no server and no account of its own.

These limits matter most when you decide whether to trust the app:

- Every device that syncs the keychain of your Apple Account can read, change and delete the encrypted items. Excluding a device in CardSafe does not change that.
- Excluding an unknown device protects only what you save or change afterwards.
- Whoever has the encrypted items and the vault key can guess passwords without a limit on attempts. Everything then depends on the strength of your app password. Every device that has opened your CardSafe since you last excluded an unknown device has the vault key, and so does anyone who finds your current recovery sheet.
- After an exclusion, the new vault key goes to every device that you confirmed as yours on the excluding device. The app can tell a device only by its name. If you confirm a foreign device, it gets the vault key too.
- If you lose every device and have no recovery sheet, your entries are lost, even if you know the password.
- If you turn on Apple Watch, anyone who wears your unlocked watch and has your iPhone in reach can read the entries you shared with it, for cards including the CVV and the PIN, without the app password. The watch is off by default.
- Nobody outside the project has audited the app.

The section [Limits and open risks](#limits-and-open-risks) has the full list.

## What CardSafe is and is not

CardSafe stores data you want to look up, such as card numbers, CVVs, PINs, identity numbers and recovery keys. It does not make payments or fill in forms. The app's code contains no network requests of its own. Data leaves the device only through Apple's services, that is iCloud Keychain, the iCloud key-value store for the sync setting, and device backups. If you turn on [Apple Watch](#apple-watch), the entries you share with it also go to the paired watch.

A forgotten password cannot be recovered. You can [replace it with a new one](#replacing-a-forgotten-password), though, if Face ID or Touch ID still lets you in on one of your devices and you have the recovery sheet. The sheet alone does not replace the password. Otherwise **Forgot password?** leaves only the reset. It deletes the vault, on all devices if sync is on.

In this paper, "vault" means the data key together with all entries sealed with it. "Sealed" means encrypted and protected against undetected changes.

## Threat model

CardSafe is built against three attackers. The first has your unlocked phone but not the app password. The second has copied the encrypted items, for example from a backup. The third holds a device you have excluded, knows the old password, the old data key and the old vault key, and can read, write and delete every synced item.

CardSafe does not defend against a compromised operating system, a modified copy of the app on your own device, or someone who watches you type the password. It relies on iOS, the Secure Enclave, Apple's cryptographic libraries and iCloud Keychain to work as documented.

| Situation | Outcome |
| --- | --- |
| A stranger opens CardSafe on your unlocked phone | They see the lock screen. After five wrong passwords, they have to wait. |
| A stranger also knows your device passcode | They can delete the whole vault through **Forgot password?**, but cannot read it without the app password or a biometric match, unless you saved the app password in Apple's Passwords app (item 13). |
| Someone copies the synced items but does not have the vault key | They cannot try any password, not even the right one. They would also have to guess 256 random bits. |
| Someone copies the items and has the vault key, for example from the recovery sheet | They can guess the app password offline, at 600,000 PBKDF2 iterations per guess. |
| Your Apple Account password is stolen | Apple states that iCloud Keychain contents stay protected in this case [19]. If the attacker still gets a device into the sync group, that device lacks the vault key, and the app there does not even ask for the password. |
| Someone knows the app password and has a device in your sync group | They can read everything until you replace the key. |
| You exclude that device as unknown | The password, the data key and the vault key are replaced. The device does not get the new vault key, and the device that excluded it never sends it one later either. Its holder therefore opens nothing even with the new password and has nothing to try passwords against. It can still delete, disrupt and, within the limits below, insert. Item 2 names the case in which another of your devices could still send it a vault key. |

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
| A device's key pair | X-Wing, the combination of ML-KEM-768 and X25519. The private half is stored only in this device's keychain. |
| Envelope for a new vault key | HPKE in base mode with X-Wing, HKDF-SHA-256 and AES-256-GCM. The purpose, the id of the new data key, the id of the receiving device and the identifier of the new vault key are bound in through `info`. |

AES-GCM encrypts and detects changes in one step [1]. Because the item id is authenticated, a ciphertext moved to another entry's place does not open. GCM requires a fresh nonce for every operation under the same key. CryptoKit generates a random one when the caller passes none [8], and CardSafe passes none. For random nonces, NIST allows at most 2^32 operations per key [1, section 8.3]. The app does not count them.

### How the parameters compare with recommendations

RFC 8018 and SP 800-132 both name 1,000 PBKDF2 iterations as a minimum [2, 3]. OWASP currently recommends 600,000 for HMAC-SHA-256, which is the value CardSafe uses [4]. OWASP's first choice, however, is Argon2id, which also has a configurable memory cost. PBKDF2 has none.

The salt has 128 bits, the minimum in SP 800-132 [2], and comes from Swift's system random number generator [10]. The iteration count is stored in the key record. If a later version raises the default, an existing record keeps its old count until you change the password or replace the key.

### What stays readable without a key

CardSafe seals card data, notes and device names. Whoever reads the keychain items can still see some metadata without the password: the number, kind and approximate length of entries, the salts and iteration counts, key ids, the vault key identifier and public keys, and the dates of key replacements and exclusions. After an exclusion they also see for which devices an envelope with the new vault key is waiting, and whether a recovery sheet is recorded as kept for the current vault key.

### Keychain settings

The items use the accessibility class `whenUnlocked`. The system releases them only while the device is unlocked, and they move to a new device through encrypted backups [12]. Backups are therefore one way to obtain the ciphertext. The exclusion note is an exception: it holds only a device id and a date and uses the class `afterFirstUnlock`, so that the iPhone can read it while locked when the [Apple Watch](#apple-watch) asks. The vault key, in contrast, uses the class `whenUnlockedThisDeviceOnly` and is not synced. According to Apple, such items do not move to another device, not even through a backup [13]. The same holds for the device's private key. iOS lets only apps from the same developer share keychain items [11]. CardSafe's only external dependency is the package KeychainManager 3.4.0, which wraps the keychain calls, including those for the copy behind Face ID or Touch ID.

## Unlocking

### The vault key on a new device

A device that received the vault only through iCloud cannot open it. Instead of the password field, the lock screen says that the vault key is missing. You bring it in one of two ways:

- A device on which CardSafe is open shows it under **Add another device**, as a QR code and as 24 words. The new device scans the code with its camera.
- The recovery sheet shows the same on paper or as a PDF. You scan it or type the words.

The app shows the vault key only while unlocked and only after you confirm with Face ID, Touch ID or the app password. The device passcode is not enough. The QR code contains the 24 words and nothing else.

The words come from the English BIP-39 list of 2048 words [24]. Each word stands for 11 bits. 24 words carry the 256 bits of the vault key and 8 checksum bits, the first byte of its SHA-256 value. CardSafe takes only this way of writing from BIP-39. The words are the vault key itself, and nothing further is derived from them. A wrong word or a wrong order usually fails the checksum. The checksum has 8 bits, so about one wrong entry in 256 passes it. The app then rejects that entry because no key record names this vault key. The first four letters identify every word, and the entry completes the rest. The entry has 24 fields with the same numbers as the sheet. It marks a field whose content is not a word of the list as soon as you leave it. Words pasted into one field are dealt out over the following fields, all 24 at once if you like.

A device accepts only a vault key for which it finds a key record. It keeps a vault key it already has next to the new one. If the items of an earlier vault reappear, for example because iCloud Keychain was turned off for a while, they can still be opened. After that the device asks for the password as usual. While the vault key is missing, the app checks no password and therefore counts no failed attempt.

### The recovery sheet

The device that creates the vault shows the recovery sheet at the end of setup. Later it is in the settings. It contains the QR code, the 24 numbered words, the date and short instructions. You can print it or save it as a PDF. The app builds the PDF in memory and hands it to the system share sheet. Whether the system writes a temporary file while sharing was not checked.

The app then asks for three randomly chosen words of the sheet, for example words 7, 15 and 22. Nothing can be pasted into these fields, and the words are not visible meanwhile. You can leave the app to look at the sheet: afterwards the check asks for the same three words and has kept what you already typed, even if the app has locked in the meantime. You can go back from the check to the sheet. Only when all three are right does the sheet count as kept. A page confirms that and says once more what the sheet is for and where to keep it, before you go on into the app. The step cannot be skipped. If you quit the app before that, the same page stands in front of your entries after the next unlock, whether you unlock with the password or with Face ID. Only the check passed on this device removes the page. A note in the synced keychain does not. The check only shows that you could look the words up somewhere. It cannot tell whether the sheet is in a safe place.

A device that received the vault key through the QR code or the words does not ask about the sheet. It assumes that the sheet exists.

When an exclusion replaces the vault key, the old sheet stops working. The overview then says so on each of your devices until you have saved the new sheet and named the three words on one of them. The app stays usable in the meantime. A note in the synced keychain records that the sheet is kept. It contains only the identifier of the vault key, and the app reads it for this reminder only.

Whoever finds the sheet also needs the synced items and your app password, or one of your devices and your face or finger.

### Password

A new password needs at least eight characters. CardSafe estimates its strength from its length, its character types and a few common patterns. The estimate is rough. CardSafe accepts a password it rates as weak only after you confirm that it is easy to guess.

NIST SP 800-63B-4 is stricter. It requires 15 characters where a password is the only factor, and a comparison with a list of common and compromised passwords [5]. That document addresses logins to online services, so it does not apply here directly. An attacker with a copy of the vault faces no attempt limit at all, though. Choose a passphrase of several random words.

### Attempt limit

The first four wrong passwords in a row cost nothing. The fifth causes a wait of 1 minute, the sixth 5 minutes, the seventh 15 minutes, and every further one 60 minutes. During the wait, the app refuses the right password too.

The app measures the wait with a clock that starts with the device and keeps running during sleep [18]. Changing the date in the settings does not shorten the wait. A restart begins the current wait again. The counter is a keychain item that does not move to another device [13].

The limit covers only the password field on the lock screen. Entering the vault key has no limit, because 256 random bits cannot be guessed. The prompt for the current password before a password change has no limit, but it appears only in an unlocked app.

### Face ID and Touch ID

If biometric unlock is on, CardSafe keeps a second copy of the data key in the keychain. This copy stays on the device [13]. It is the data key itself, so it reads the entries without the password and without the vault key. The app still does not open the vault with it while the vault key that the stored key record names is missing on the device. It then asks for the 24 words, as on a new device. The copy carries the flag `biometryCurrentSet`, so the system invalidates it when someone adds or removes a finger or enrolls Face ID again [15]. The Secure Enclave evaluates the condition [11]. The device passcode does not open this copy.

Apple gives the chance that a random person passes as less than 1 in 1,000,000 for Face ID and less than 1 in 50,000 for Touch ID. The chance is higher for twins, for siblings who look alike and for children under 13 [16]. You can turn biometric unlock off in the settings.

### Replacing a forgotten password

On the lock screen and in the settings, **Forgot password?** leads to a new password without losing entries. You enter the 24 words from the sheet, set the new password and confirm it with Face ID or Touch ID. The words supply the vault key, and the biometric match releases the copy of the data key. With both, the app writes the key record anew. The device passcode is not enough. The app asks for the match at the very end, so that the data key is not in memory while you look for the sheet.

The data key, the vault key and the sheet stay as they are. With sync on, the new password then applies on your other devices too, and Face ID goes on opening them. This way is open only while biometric unlock is on and the copy is still valid. If you enrolled Face ID again and have not entered the password since, the copy is gone.

The sheet is no protection here against somebody whom Face ID or Touch ID lets through: they can read the entries anyway, can have the app show them the 24 words, and can use these to replace your password with one of their own. With sync on, it then applies on all devices, and they can turn on the watch with it. If you have enrolled another face or somebody else's fingers on the device, this holds for those people too.

### While the app is open

The data key is in memory while the vault is unlocked. When a window of the app is not in the foreground, the app covers it, so the picture in the app switcher shows none of its content. On iPad the app can have several windows, and each gets its own cover. The automatic lock has a delay from zero to five minutes, with five seconds as the default. CardSafe checks this delay when you return to the app. Until then the key can stay in the memory of the suspended app, even with the setting **Immediately**.

In the unlocked app you see, copy and edit your entries without further confirmation. The card number, the CVV, the PIN and the content of a note are masked until you reveal them, and only one value of a card is revealed at a time. That protects against a look over your shoulder, not against somebody who holds the unlocked app: they read every entry.

The app asks for a further confirmation with Face ID or Touch ID or, failing those, the app password before it shows the vault key, before it excludes a device and before it deletes everything. The device passcode is not enough for that. Nor is a face or finger that somebody has newly added with the device passcode: a match counts only if it gives out the copy of the data key, and the system invalidates that copy then. The app takes the device passcode only on the lock screen [17], for the reset and for adopting a vault that was set up anew. There is no valid app password there that it could ask for, and neither way shows an entry. It asks for the app password itself before you change it, unless you are replacing a forgotten one, and before you turn the watch on. It joins two vaults only after you have entered the vault key and the password of the other one.

When the app locks, it discards the data key and the decrypted lists. The lock screen stands in a window of its own above everything else, and what lies beneath can be neither seen nor operated, not by VoiceOver either. A form that was open stays beneath it, so that nothing you typed is missing after you unlock. This holds for a new or edited card or note, for the check of the three words, for joining, for excluding a device and for the explanation of the watch. What is in that form stays in memory meanwhile. For a card you are editing, that includes its number, its CVV and its PIN, and while joining it includes the vault key of the other vault that you entered. A page that shows the vault key of this vault does not keep it: it hides the key when the app locks and shows it again only after a new confirmation. When the app finds that the device was excluded, that the password or the vault key was replaced, or that the vault was joined or deleted, it discards the open form as well.

Copied values stay on the device and expire after 60 seconds.

## Sync and the role of Apple

Sync is off at first. When you turn it on, CardSafe marks its items as synchronizable, and iCloud Keychain distributes them. A device that finds synced items when it unlocks the vault turns the setting on by itself. According to Apple, these items are end-to-end encrypted, so Apple cannot read them [19]. CardSafe's own encryption is a second layer under that.

A new device joins the sync group when an existing device approves it or through iCloud Keychain recovery [20]. For accounts with two-factor authentication, recovery uses a device passcode [21], and Apple limits it to ten attempts [22]. The security of the Apple Account and of the device passcodes therefore decides who receives the encrypted items.

Changing or deleting a synced item affects all copies [14]. CardSafe cannot take this ability away from a single device. When you turn sync off, the app keeps the items on that device and removes them from iCloud, and thereby from the other devices.

While the app is in the foreground, it looks for changes every five seconds. A device that is offline, or on which nobody opens CardSafe, learns nothing.

## Devices and exclusion

Each device that has opened the vault with the vault key and the password writes a sealed device record with its name, its type, its public key, and the times it was added and last seen. The other devices show a notice about a new one and ask whether it is yours. A modified app could read the items without registering.

You can exclude a device in two ways. Both need sync, because the exclusion reaches the device through iCloud.

**It's mine, but retired** takes the device off the list. When the app on that device finds the note, it locks and deletes its biometric copy. The password and the data key stay the same. With the password, the device comes back as a new entry. This choice gives no protection against someone who knows the password.

**I don't know this device** replaces the password, the data key and the vault key. Before you confirm, the app shows which of your other devices will need only the new password and which will also need the 24 words of the new vault key. Your previous recovery sheet stops working.

### Device keys and the new vault key

Each device generates a key pair when it first opens the vault. The scheme is X-Wing [27], which combines ML-KEM-768 [26] with X25519 and, according to its specification, is secure as long as one of the two is. ML-KEM is the key encapsulation scheme standardised by NIST that is meant to withstand a quantum computer. CryptoKit provides X-Wing from iOS 26 [28]. The private key stays in the device's keychain, and the public key is in the device record.

When an unknown device is excluded, the excluding device generates a new vault key. For each remaining device that it knows, it encrypts the new vault key to that device's public key with HPKE [25] and stores the result as an envelope in the synced keychain. The excluded device gets no envelope, and the excluding device sends it none at any later exclusion either. A device that finds its envelope opens it with its private key and then asks only for the new password. It stores the new vault key only once the password has used it to open the key that the device follows anyway.

A device knows another one if you confirmed that one there as yours, or if that one was already registered when this device joined the vault. What it remembers is a fingerprint of the public key. The reason: a device record is sealed only with the data key, and the holder of the device you are about to exclude has that key too. They can write a record of their own or put their public key into the record of one of your devices. Such a record matches no remembered fingerprint and gets no envelope. If the record belongs to a device you confirmed, the overview says that a known device has changed and asks whether to keep or exclude it. That also happens without an attacker, when the device was restored from a backup, because a backup does not carry the private key. The device itself writes its own key back the next time it opens the vault.

A device also remembers which devices it has excluded, by id and by the fingerprint of the public key, for both kinds of exclusion. The list is stored on the device, outside the synced keychain, so the holder of an excluded device cannot remove it. If the record of such a device appears again, because its holder put it back or because the device wrote it late, the excluding device shows it as excluded and offers only to exclude it again. It sends it no vault key and does not seal it again with the new data key. A record that carries the same public key under another id is treated the same way. Your other devices learn of an exclusion through the exclusion note. A device that sees the note for a device it knows adds that device to its own list. An excluded device that comes back with the password registers under a new id and with a new key pair.

The envelope creates no trust. HPKE in base mode says nothing about the sender [25], and anyone who can write to the keychain can add, replace and delete envelopes. Which key record a device follows is therefore decided by the pin and the handovers alone, as the next section describes. An envelope is opened only if it names exactly the data key and the vault key that this record names. A damaged, foreign or older envelope only makes the device ask for the 24 words.

A device that the excluding device does not know gets no envelope. It shows that a new vault key is missing, and you enter the new words. You find them on the excluding device under **Add another device** or on the new sheet.

An ordinary password change and **It's mine, but retired** do not replace the vault key.

### How a key is replaced

```mermaid
sequenceDiagram
    participant A as Your device
    participant K as Synced keychain
    participant B as Your second device
    participant X as Excluded device
    A->>A: Generate new data key and new vault key
    A->>A: Remember X as excluded
    A->>A: Store the new vault key next to the old one
    A->>K: Old data key, sealed with the new one
    A->>K: Envelope with the new vault key for B
    A->>K: New key record with signed handover
    A->>A: Move the pin to the new key
    A->>K: Delete all other key records
    A->>A: Delete the old vault key
    A->>K: Delete envelopes for other devices
    A->>K: Seal entries again with the new key
    A->>K: Exclusion note for X
    K->>B: Handover, checked against the pin
    B->>B: Move the pin, lock
    K->>B: Envelope
    B->>B: Open the envelope, ask for new password
    K->>X: Exclusion note
    X->>X: The unmodified app locks
```

Two mechanisms keep your devices on the right key.

**The pin.** Each device remembers the one key it writes with, as the key's id and public key. It takes the pin from the vault it creates or from the first vault that the password opens. If a password later opens only a vault with another key, the device refuses it.

**The handover.** The replacing device signs the statement "key A is followed by key B" with a key derived from A. The derivation is HKDF [6]. The device signs twice, with Ed25519 [7] and with ML-DSA-87 [23], and a handover is valid only if both signatures are. ML-DSA is the signature scheme that NIST standardized to withstand a quantum computer. Ed25519 stays alongside it because it has been studied for longer. A handover therefore takes several kilobytes. Other devices can check it while locked, because the public key in the pin is enough. The pin moves only along valid handovers. A device on key B no longer accepts handovers signed with A.

The holder of the old key can also sign a handover away from A. If a device finds two different successors, it does not choose. It stays locked and offers **Adopt the new CardSafe**. It shows the same offer when it finds a vault without a connection to its own. Agree only if you reset CardSafe or replaced the key yourself. Then type only the new password. A vault planted by an attacker who does not know the new password does not open with it.

If the replacement is interrupted, either nothing has changed or the next unlock finishes it. No entries are lost, because the old data key is stored under the new one first. The excluding device does not lock itself out. It stores the new vault key before anything else and keeps the old one until the new key record is stored. If the keychain reports a failure while storing the new record, the device discards the new vault key only after checking that the record is not in the keychain. It therefore always has the vault key of the key record it follows. It writes the envelopes before the record, so that a device that sees the record finds its envelope.

### The 30-day period

A device that was offline may still save entries with the old key. For 30 days, your devices accept these entries and seal them again with the new key. The start date is authenticated and cannot be moved. Entries that arrive later are skipped. The holder of the old key can use the same period.

## Two vaults in one keychain

If you set CardSafe up anew on a second device before the first device's vault has arrived there, or while sync was off, two vaults end up in the same iCloud Keychain. Each has its own data key, its own vault key and its own password. Each device reads only the entries of its own vault and skips those of the other. Nothing is lost.

**Detection.** An unlocked device reports a second CardSafe on the overview when it finds a key record that is not its own, that nothing has replaced as far as it knows, and whose key it cannot read. It checks this every time it looks for news. The notice says only what the device sees: that a second CardSafe lies there which it cannot read. The app cannot check whether it comes from you, and the first paragraph of the explanation says so. If you do not know of a second CardSafe, you hide the notice with **Not mine**. Only this device remembers that, and nothing is deleted.

**Which vault remains.** Two vaults become one, and which one remains is fixed: the one whose data key has the lower id. It does not depend on the device you merge on. Before you enter anything, the app tells you whether the CardSafe of this device remains or that of the other one, and so whose password and whose recovery sheet are valid afterwards. The fixed direction has a reason: if you merge on both devices before either has heard of the other, both write the same handover, put the same key away and delete the same key record. Nothing either writes contradicts the other.

**Merging.** You enter the vault key and the password of the other vault on one of the two devices. With them the device opens that vault's key record and holds both data keys. After that it does the following, in this order:

1. The device stores the data key of the vault that is absorbed, encrypted under the data key of the vault that remains, as it does when a key is replaced. From then on, all devices of the remaining vault read the entries of the other one.
2. It signs a handover "this key is followed by the remaining one" with the key it has put away. The handover is marked as a merge, the mark is signed with the rest, and it holds only from the higher id to the lower one. The handover has a keychain item of its own and is not part of the remaining vault's key record. That record is not written at all during a merge. If another device changes the password at the same time, neither the new password nor the handover is lost.
3. It deletes the key record of the vault that is absorbed and seals that vault's entries with the remaining key.

If the CardSafe of this device remains, nothing else changes here. The device does not store the vault key of the other vault. If the CardSafe of the other device remains, this device moves over: its pin moves to the remaining key, it stores the vault key you have just entered, forgets its previous one, renews the copy for Face ID and writes its device record under the remaining key. From then on it opens with the password of the other vault.

**The recovery sheet.** After a merge only the sheet of the vault that remains is valid. If the CardSafe of this device remains and its sheet has not been saved yet, the app does not merge but leads to the sheet first: otherwise no valid sheet would be left. If the other one remains, its sheet counts as saved on this device, because you have just typed or scanned its words. The reminder of a missing sheet stays on the overview, also while the second CardSafe is reported there.

**The devices of the other vault.** The merging device does not record them as known. It shows them on the overview as devices that came with the other CardSafe, and you confirm or remove them. Until then none of them is sent the new vault key at a later removal. The reason: whoever holds the data key of the other vault, such as a device that was removed there, can have written a device record there.

**The device whose vault was absorbed.** It finds the handover, its pin moves to the key of the remaining vault, and it locks. The lock screen says that its CardSafe was merged with a second one and that the other one remains. It asks for the vault key of the remaining vault first and for its password second. Its previous recovery sheet opens nothing any more, and its previous password only if it was the same. The lock screen and the question behind **Forgot password?** also say there that a reset deletes the merged CardSafe with all its entries and that the way forward is the vault key and the password of the other CardSafe. A device concludes that a merge brought it here only from handovers whose signature it has checked, and it keeps saying so when the remaining vault replaces its key later. Whatever the device saved before it learned of the merge is taken over by the devices of the remaining vault within the [30-day period](#the-30-day-period).

**Wrong input.** Words that are not a vault key, that belong to this device's own vault or that belong to no second vault in the keychain are rejected before any password is tried. A wrong password for the other vault counts like one on the lock screen, and with the fifth the app locks. The page says so and shows the number of free failed attempts. This input is the one place where somebody who has the open device and the other vault's sheet could try passwords on that vault. The right password does not reset the count, because it is not the password of the open vault.

**Interruption.** If the merge stops before step 1, nothing has changed and the notice stays. If it stops after step 1, the devices of the remaining vault already read the entries of the other one, and the next time one of them loads the list, the rest is done, because the other data key is then at hand under theirs. A second run on the merging device ends in the same state. If the device itself moves over and stops between the handover and storing the new vault key, it follows the handover at its next launch like any other device of its previous vault and asks for the words.

**Removing a device next to a second vault.** When you remove a device as unknown, the app deletes all key records of its own vault except the new one. It leaves the record of a second vault that was not merged, and also that vault's envelopes and the note about its sheet. It tells that vault by its record being wrapped with another vault key than the one it is replacing.

If both vaults have the same password and one device has both vault keys, the password opens both key records there. If that device's key has the lower id, it merges the vaults without asking, in the same way. The other device then locks and asks for the vault key of the remaining vault and for the password, which is the same as before. If the device's key has the higher id, it reads both vaults and does not merge. It leaves the entries of the other vault under that vault's key, so that the other device goes on reading them.

## Apple Watch

CardSafe has an app for Apple Watch. It is off by default and then only shows how to turn it on. This part is new. It was tried once by hand on an iPhone with a paired watch; only the iPhone side is tested automatically.

### What turning it on changes

You turn the watch on in the settings of the iPhone app. The app first explains what that means and asks for the app password. After that you can share single cards and notes with the watch. Sharing one needs no further confirmation: whoever operates the unlocked app can do it. What you do not share never reaches the watch.

From then on, shared entries are protected differently from all others: the watch reads them without the app password and without the vault key. That is why the feature is off by default.

### The watch's key

When you turn the watch on, it creates an X-Wing key pair [27][28]. The private half is stored in the watch's keychain with the accessibility class `whenPasscodeSetThisDeviceOnly`. According to Apple, items can be stored in this class only on a device with a passcode. The system hands them out only while the device is unlocked, they never move to another device, and they are deleted when the passcode is removed [29]. If the watch has no passcode, no key is created and the feature stays off. The iPhone fetches the public half through WatchConnectivity, the connection between an iPhone and its paired watch [30]. The app on the watch has to be open for that.

### Copies on the iPhone

For every shared entry the iPhone makes a copy and seals it with HPKE [25] to the watch's public key. It also keeps a sealed list with the id, kind and title of the shared entries and the last four digits of the cards. The purpose, the entry's id and the fingerprint of the watch's key are bound into the encryption. A copy therefore opens only as the entry it was made for. The iPhone cannot open the copies again. A card's copy holds its title, holder, number, expiry date, CVV and PIN, a note's copy its title and content.

The copies, the list and the watch's public key are stored in the iPhone's keychain. They are not synced and have the accessibility class `afterFirstUnlockThisDeviceOnly`. The system hands them out once the iPhone has been unlocked after a restart, and they do not move to another device [31]. That is weaker than `whenUnlocked` for the other items. It is needed because the app hands out the copies from the background while the iPhone is locked.

The iPhone renews a copy when you change the entry, and deletes it when you delete the entry or stop sharing it. It picks up changes from other devices as soon as the app is unlocked and reloads its lists.

### Reading on the watch

The watch stores no entries. When you open the app, it asks the iPhone for the list, and when you tap an entry, for that entry. The system wakes the app on the iPhone in the background for this [30]. The app answers without opening the vault: it passes on the sealed bytes. Before it does, it looks for an exclusion note for this iPhone, also while the iPhone is locked. If it cannot read that, it hands out nothing, and the watch asks you to unlock the iPhone. That is the case after a restart until the first unlock, and on a locked iPhone also if an older version of the app wrote the note. The watch opens the bytes with its private key, shows the entry and discards it as soon as the app is no longer in the foreground. That is also the case when you lower your arm. The CVV, the PIN and a note's content appear only after a tap. Until a tap, the card number shows only its first and last four digits, and a number with fewer than twelve digits only its last four. At most one of card number, CVV and PIN is uncovered at a time. Unlike the iPhone, the watch asks for no Face ID and no passcode for this. If the iPhone is not in reach, the watch shows nothing.

Every request names the fingerprint of the key the watch holds. If it does not match the key the copies were sealed to, the iPhone deletes all copies and turns the watch off. That happens when the app was reinstalled on the watch, or when the watch lost its passcode and with it its key. You then turn the watch on again.

### Turning it off

When you turn the watch off, the iPhone deletes the watch's public key, the list and all copies. It does not remember which entries were shared: after you turn the watch on again, nothing is shared. The watch deletes its key the next time it asks the iPhone and learns that nothing is there for it any more. The same happens when you reset the app, when another device excludes this iPhone, and when another device has replaced the data key or deleted the vault. The app does not have to be unlocked for that: it checks each time the watch asks. What it can see at that moment is described under [Limits and open risks](#limits-and-open-risks), item 44.

## Limits and open risks

**Apple Account and sync**

1. Every device in the sync group can read, write and delete the encrypted items. An excluded device can delete the vault, damage records and so lock your devices out. Remove the device from your Apple Account and change that password. CardSafe keeps no backup of its own.
2. An excluded device still receives the new key record and every envelope. Without the new vault key it cannot try a password against them. This holds only as long as none of the envelopes goes to a key whose private half its holder has. The device that excluded it never makes out an envelope to its id or its public key again. Another of your devices does so only if it never saw the exclusion note. If the holder deleted the note and put the device record back before that device looked, and you later exclude from there, the excluded device gets the new vault key. See also items 20 and 21.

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
13. Someone with your unlocked device and its passcode can delete the vault without the app password. iOS sometimes offers to save a new app password in Apple's Passwords app. If you accept, they can look it up there and open the entries as well. CardSafe does not turn this offer off.

**Vault key**

14. The vault key is replaced only when you exclude an unknown device. Until then, every device that opened your CardSafe knows it, and so does anyone who photographed the QR code or copied the sheet. Against them, only the app password helps until then.
15. Without a device that has the vault key and without a recovery sheet, the vault can no longer be opened, not even with the right password and all items from iCloud. Restoring a backup onto a different device does not bring the vault key along [13].
16. The vault key is stored in the device's keychain without further encryption by CardSafe. Whoever can read the keychain of an unlocked device has it. On the sheet it is in plain text. If you copy the words, they stay on this device's clipboard for up to 60 seconds.
17. Two devices that each set up a vault of their own have different vault keys. The same password does not merge them. They stay apart until you merge them by hand on one of the two. See [Two vaults in one keychain](#two-vaults-in-one-keychain) and items 29 to 39.
18. The app reads the vault key identifier in a key record before anything can authenticate it. Whoever changes it makes a device ask for the vault key although it has it. Face ID does not open the vault on that device then either. They cannot read anything that way.

19. The note that the recovery sheet is kept is stored unprotected in the synced keychain. Whoever can write there can forge it. The reminder about the new sheet is then missing after an exclusion, and nothing else follows from it. The sheet that a new vault requires on the device that created it is cleared only by the check passed on that device. A device that received the words assumes without a check that the sheet exists.

**New vault key after an exclusion**

20. Which devices get the new vault key depends on which ones you confirmed on the excluding device. The app shows you only a name, a type and a time for that, and none of these is protected against the holder of the old data key. If they add a device record with their own key before the exclusion and you confirm it, they get the new vault key. The same holds if they put their key into the record of a device that you confirm only afterwards. The app offers no comparison of fingerprints between two devices. Confirm only devices that you have just added yourself, and look at the list of devices that keep access before you exclude.
21. A device that newly joins the vault takes the devices it finds there as known without asking. If you later exclude from that device, a record that someone slipped in before it joined gets an envelope too. Your older devices would have reported it as a new device. A record whose id has an exclusion note is not taken as known.
22. A device that the excluding device does not know needs the 24 words of the new vault key. The same holds if its envelope was deleted or damaged before it opened the vault with the new password, and if it has lost its private key.
23. If a second exclusion fails after the envelopes are written and before the new key record is stored, it has overwritten the envelopes of the first. A device that had not yet caught up with the first then needs the words.
24. If a device finds two successors for its key and you adopt the new CardSafe, it accepts an envelope for any key record it finds. Which vault opens is then decided by the password alone, as on a new device.
25. The device's private key is stored in the keychain without further encryption by CardSafe. Whoever has it and the envelopes has the vault key.
26. X-Wing is specified in an Internet-Draft and is not an adopted standard [27]. CardSafe uses the version that ships with CryptoKit [28].
27. A record with the public key of an excluded device counts as excluded on the excluding device. The holder of the old data key can read public keys. If they put the public key of one of your devices into a record of their own and you exclude that record, your device counts as excluded there too. It gets no envelope and cannot be confirmed. To bring it back, exclude it there as retired and enter the password on it. It then registers with a new key pair.
28. The list of excluded devices is kept in the app's settings on the device, not in a keychain. It is lost when the app is deleted or reset. After that the device goes by the exclusion notes alone.

**Merging two vaults**

29. The notice about a second CardSafe rests on a key record that the app cannot authenticate. Whoever can write to the keychain can place one. It triggers nothing but the notice: a vault is only taken over once you enter its vault key and its password. Enter them only for a vault you set up yourself. Otherwise somebody else's entries end up among yours.
30. If both devices merge before either has heard of the other, they write the same things, and the vault with the lower key id remains. The tests reproduce this with four rules by which a keychain could settle conflicting writes: the later one wins, the earlier one wins, a deletion wins, a change wins. How iCloud Keychain actually settles such conflicts was not tested, and this version has not merged two real devices.
31. A reset deletes everything CardSafe has in the keychain, so both vaults, and after a merge the merged one. In Settings the app says so before deleting, as long as it detects the second vault. On the lock screen it says so when the device's vault was absorbed into another one. A locked device with a second vault next to its own that was not merged does not detect it: there **Forgot password?** does not mention the second vault and deletes it all the same.
32. The merge replaces nothing. The password, the data key and the vault key of the remaining vault stay as they are. Item 7 applies to the data key of the vault that was absorbed: whoever holds it can insert entries for 30 days.
33. Every device of the vault that was absorbed then needs the 24 words and the password of the remaining vault. It gets no envelope. This also applies to further devices when the merging device itself has moved over.
34. **Not mine** hides the notice on this device only, and only until the app is reset there. The second vault stays in the keychain.
35. If sync is off on the merging device, the other device does not learn of the merge. What happens when sync is turned on again later was not tested.
36. Only the merging device knows which devices came with the other vault and shows them with the fitting notice. Another device of the remaining vault shows them as new devices, with the sentence that your password was entered there. For a device that has not come over yet, that sentence is not true. You can still confirm or remove it there, and from there, too, it gets a new vault key only once it is confirmed.
37. A removal leaves a second vault alone only if its key record is wrapped with another vault key than the one that is replaced. The removed device is removed only from the vault you remove it in. If it had opened the second one as well, it goes on opening it.
38. If both vaults have the same password and the device with the higher key id has both vault keys, it does not merge by itself. It reads the entries of both vaults, leaves those of the other one under that vault's key and reports no second CardSafe. The notice and the merge are then offered on the other device only.
39. Whether the app holds the merge back for the sheet of the remaining vault depends on what the merging device knows about that sheet. If it moves over itself, entering the words counts. It cannot check whether you still have the sheet of the remaining vault.

**Apple Watch**

40. Shared entries depend neither on the app password nor on the vault key. Whoever wears your unlocked watch and has your iPhone in reach can read them. The iPhone does not have to be unlocked for that, and the app does not have to be open.
41. Whether the watch locks when you take it off depends on its wrist detection. If that is off, a watch that was unlocked once stays unlocked. CardSafe does not check this setting.
42. The watch's private key is stored in its keychain without additional encryption by CardSafe. Whoever has it and the copies from the iPhone's keychain reads the shared entries. Whoever can read only the iPhone's keychain sees the ids and the number of the shared entries.
43. The iPhone does not verify by itself whom it takes the public key from and whom it sends the copies to. It relies on WatchConnectivity reaching only the CardSafe app on the paired watch. There is no comparison of fingerprints.
44. If another device has changed or deleted a shared entry, the watch shows the old version until the app on the iPhone has been unlocked and has reloaded its lists. The iPhone sees an exclusion only once iCloud has delivered the note to it. It sees that another device has replaced the data key only while it is itself unlocked, because the key records use the class `whenUnlocked`. Until then the watch goes on reading.
45. The app on the watch and the connection between watch and iPhone were tried only once by hand on real devices and have no automated tests, see [How it was tested](#how-it-was-tested).

**Verification**

46. No external audit has taken place. The handover protocol and the distribution of the vault key were designed for this app and have not been formally analysed.

## How it was tested

The project has 261 unit tests and 58 user interface tests. For this paper all of them ran on an iPhone simulator with Xcode 27.3 and passed.

Of the unit tests, 40 deal with the vault key. Among other things they check that a second device without it opens nothing with any password, that the key record and the right password yield no data key without it, and that the words reproduce the examples published for BIP-39. They also check that a device keeps the vault key of an earlier vault when it receives a second one, that a forged note in the synced keychain does not clear the sheet that a new vault requires, and that Face ID opens nothing while the vault key is missing on the device. Seven of them deal with replacing a forgotten password: without a biometric match, with foreign words or with an outdated copy of the data key, the old one stays.

Of the unit tests, 36 deal with key replacement. Many of them model an attacker who holds the old password and the old data key and changes stored items at will. Ten scripted attack sequences check that this attacker cannot read anything saved by a device that uses the new key. Each runs twice, once with an attacker who also knows the new vault key. The moves include planting and deleting envelopes. Other tests stop the replacement at four points and check that no entry is lost.

Of the unit tests, 18 deal with replacing the vault key. In them, every device has its own vault key store and its own key pair. One test gives the excluded device the new password and checks that it opens neither a key record nor an envelope. The same test fails when the code is changed so that the vault key stays the same on exclusion. Further tests check that a confirmed device follows without the words, that a forged device record and a swapped public key get no envelope, and that a damaged, a foreign and an older envelope lead no device anywhere. One test puts the record of an excluded device back, deletes its exclusion note and checks that a second exclusion sends that device nothing. It fails when the excluding device forgets whom it excluded. Further tests check that such a record cannot be confirmed, that a device keeps an exclusion it saw on another device, and that an excluded device comes back with a new key pair. One test stops the exclusion after every single write, to the keychain and to the app's settings, and checks that the device then opens with the old or the new password. Another lets every keychain write succeed and then report a failure, and checks the same. Two tests let an envelope arrive or vanish while the password is being tried. One follows a device after you adopted the new CardSafe and checks that a planted vault with its envelope does not open with a password its author does not know. Three more tests cover when a device makes a new key pair, and one covers the window that hides the app in the app switcher.

Of the unit tests, 32 deal with two vaults that were set up separately. In them, each of the two devices has its own vault key, its own password, its own key pair and its own count of wrong passwords. The tests check that both devices report the second vault and name the same one as the one that remains, that **Not mine** deletes nothing and survives a relaunch, and that wrong words and a wrong password change nothing. One test merges once from the one device and once from the other and checks that the same vault remains both times and that the device that moves over opens with that vault's password only. One test lets both devices merge before either has heard of the other, in both orders and under each of the four conflict rules of item 30, and checks that both devices then open the same vault with all entries. With the earlier version, in which the vault of the merging device remained, it fails in every case. One test changes the password on one device while another merges on the old state, again under all four rules, and checks that only the new password opens afterwards and the handover still holds. One test removes a device as unknown next to a second vault and checks that the second vault still opens and can still be merged. It, too, fails with the earlier version. One test stops the merge at three points and in both directions and checks that the entries of both vaults stay readable and that the next load or a second run ends in the same state. Further tests check that the devices of the other vault do not count as known and get no envelope before they are confirmed, that nothing is merged while the sheet of the remaining vault is not saved, that two handovers pointing at each other leave both devices with the vault of the lower id, that a forged handover does not make the lock screen speak of a merge, and that a device keeps saying so when the remaining vault replaces its key later. The rest follow the device whose vault was absorbed: it locks, counts no wrong password while the vault key is missing, opens with the vault key and the password of the remaining vault and sees the entries of both.

Five user interface tests walk through the notice, the explanation with the statement which CardSafe remains, the input with one wrong attempt each and the closing page, once for each direction. They confirm the device that came with the other vault, hide the notice and check it after a relaunch, follow the lock screen of the device whose vault was absorbed, and read the question behind **Forgot password?** there. The case in which the app leads to the recovery sheet first has no user interface test.

Of the unit tests, 28 deal with Apple Watch. In them the watch is the code that also runs on the watch, with a key store in memory. Both sides exchange their messages in the same encoding as two devices do. One test checks that only a shared entry gets a copy, that another key does not open it, and that the watch reads it while the vault is locked. The same test fails if the code is changed so that entries which are not shared get a copy too. Further tests check that the watch is off by default, that turning it on takes the app password, that the PIN is in the copy only in sealed form, that the watch covers the middle of the card number and uncovers only one covered value at a time, and that changing an entry, deleting it and no longer sharing it renew or remove the copy. They also check that turning the watch off, resetting the app and an exclusion delete all copies, that another or a lost watch key deletes them as well, and that the watch refuses a copy that was sealed as another entry, as the list, to another key or for another fingerprint. Further tests check that a replaced data key and a deleted vault turn the watch off even while the vault is locked, that the watch gets nothing while the exclusion cannot be read, and that turning the watch on stops if the vault is locked, deleted or excluded in the meantime. One user interface test checks that the switch is off and that turning it on leads through the explanation and the app password.

The tests leave these gaps:

- The app for the watch has no automated tests. An earlier state was tried once by hand on an iPhone with a paired watch: turning it on, sharing an entry and showing it worked. Not checked on purpose are waking the iPhone app in the background, the check for a passcode on the watch, turning it off, and an exclusion. Showing the PIN and the covered card number came later and ran only in a watch simulator.
- How the app behaves on a locked iPhone, or on one that was just restarted, was not checked on a real device. A simulator does not lock its keychain. The tests imitate a keychain that cannot be read.
- No automated test syncs two real devices through iCloud. The tests simulate several devices on one shared keychain, without the delays and conflicts of iCloud.
- The simulator does not enforce the biometric protection of the key copy.
- Scanning the QR code with the camera was not tested. The simulator has no camera, and the tests type the words.
- No automated test covers VoiceOver, large text or the reduced motion setting.
- The unit tests for the vault use 10 PBKDF2 iterations to save time.
- The user interface tests run without animations to save time. Most of them do not walk through the setup: the app sets the vault up at launch for them, on the same path the setup takes. Only the tests of the setup use its pages.

## References

Sources 1 to 23 were opened and checked on 24 December 2026, source 24 on 27 December 2026, sources 25 to 28 on 28 December 2026. Sources 29 to 31 were read on 28 December 2026 in the documentation that ships with Xcode 27.3.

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
25. IRTF, RFC 9180, *Hybrid Public Key Encryption*, 2022. <https://www.rfc-editor.org/rfc/rfc9180.html>
26. NIST, *FIPS 203: Module-Lattice-Based Key-Encapsulation Mechanism Standard*, 2024. <https://csrc.nist.gov/pubs/fips/203/final>
27. IRTF, Internet-Draft draft-connolly-cfrg-xwing-kem, *X-Wing: general-purpose hybrid post-quantum KEM*, version 11, 2026. <https://datatracker.ietf.org/doc/draft-connolly-cfrg-xwing-kem/>
28. Apple Developer Documentation, CryptoKit, *XWingMLKEM768X25519*. <https://developer.apple.com/documentation/cryptokit/xwingmlkem768x25519>
29. Apple Developer Documentation, Security, *kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly*. <https://developer.apple.com/documentation/security/ksecattraccessiblewhenpasscodesetthisdeviceonly>
30. Apple Developer Documentation, WatchConnectivity, *WCSession sendMessage(_:replyHandler:errorHandler:)*. <https://developer.apple.com/documentation/watchconnectivity/wcsession/sendmessage(_:replyhandler:errorhandler:)>
31. Apple Developer Documentation, Security, *kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly*. <https://developer.apple.com/documentation/security/ksecattraccessibleafterfirstunlockthisdeviceonly>
