import CryptoKit
import Foundation
import KeychainManager

/// A random secret that takes part in wrapping the data key. It is made together with the vault and
/// never enters iCloud: a device has it because it made the vault or because the user gave it the secret's words.
/// Whoever gets hold of the synced items alone has nothing to try passwords against.
struct VaultSecret: Equatable, Sendable {
    private static let byteCount = 32
    static let wordCount = 24

    let bytes: Data

    init() {
        bytes = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    init?(bytes: Data) {
        guard bytes.count == Self.byteCount else { return nil }
        self.bytes = bytes
    }

    /// Names the secret in a key record, where everybody can read it. It tells which secret a record
    /// was wrapped with and gives nothing of the secret away.
    var id: Data {
        Data(SHA256.hash(data: Data("CardSafe secret id".utf8) + bytes).prefix(8))
    }

    /// The secret as a person can copy it: 24 words, the last of which carries a checksum.
    var words: [String] {
        Mnemonic.words(for: bytes)
    }

    /// The words with single spaces between them, as the QR code holds them.
    var phrase: String {
        words.joined(separator: " ")
    }

    /// Reads the words however they were typed or scanned. Nil when one is not in the list, their number
    /// is wrong or the checksum fails, so a slip is caught here, before the secret is tried on anything.
    init?(phrase: String) {
        guard let bytes = Mnemonic.bytes(for: Mnemonic.words(in: phrase)), bytes.count == Self.byteCount else {
            return nil
        }
        self.bytes = bytes
    }
}

/// Bytes written as words the way BIP-39 does it: the bytes, followed by the first bits of their SHA-256,
/// cut into groups of eleven bits that each pick one of 2048 English words. Only the encoding is taken
/// from there. The words stand for the bytes themselves, and no seed is derived from them.
enum Mnemonic {
    /// The English list of BIP-39, in its order. The first four letters tell every word from the others.
    static let wordList: [String] = {
        guard let url = Bundle.main.url(forResource: "bip39-english", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            fatalError("The word list is missing from the app")
        }
        let words = text.split(whereSeparator: \.isNewline).map(String.init)
        precondition(words.count == 2048, "The word list has \(words.count) words")
        return words
    }()

    private static let indices = Dictionary(uniqueKeysWithValues: wordList.enumerated().map { ($1, $0) })

    static func isWord(_ text: String) -> Bool {
        indices[text] != nil
    }

    /// One bit of checksum for every 32 bits, so 32 bytes give 24 words. Takes 16 to 32 bytes in steps of four.
    static func words(for bytes: Data) -> [String] {
        precondition(bytes.count % 4 == 0 && (16...32).contains(bytes.count), "BIP-39 has no encoding for \(bytes.count) bytes")
        var words: [String] = []
        var buffer = 0
        var bits = 0
        for byte in bytes + SHA256.hash(data: bytes).prefix(1) {
            buffer = (buffer << 8 | Int(byte)) & 0x7FFFF
            bits += 8
            if bits >= 11 {
                bits -= 11
                words.append(wordList[buffer >> bits & 0x7FF])
            }
        }
        return words
    }

    /// Nil when a word is not in the list, their number fits no length or the checksum does not hold.
    static func bytes(for words: [String]) -> Data? {
        guard words.count % 3 == 0, (12...24).contains(words.count) else { return nil }
        var decoded = Data()
        var buffer = 0
        var bits = 0
        for word in words {
            guard let index = indices[word] else { return nil }
            buffer = (buffer << 11 | index) & 0x7FFFF
            bits += 11
            while bits >= 8 {
                bits -= 8
                decoded.append(UInt8(buffer >> bits & 0xFF))
            }
        }
        // The bits behind the bytes are the checksum. Writing the bytes out again shows whether it holds.
        let bytes = Data(decoded.prefix(words.count / 3 * 4))
        return Mnemonic.words(for: bytes) == words ? bytes : nil
    }

    /// The words in a text, whatever stands between and around them: upper case, line breaks,
    /// numbers such as "7." in front, commas behind.
    static func words(in text: String) -> [String] {
        text.lowercased().split(whereSeparator: \.isWhitespace)
            .map { String($0.filter(\.isLetter)) }
            .filter { !$0.isEmpty }
    }
}

/// Keeps secrets in the keychain of this device only. Neither iCloud nor a backup restored to another
/// device carries them, and they stay when the app is deleted and installed again.
/// Each is kept under its id, and a key record names the one it needs. Mostly there is one. While a device
/// replaces the secret it keeps the old and the new one, so that whichever key record is stored can still be
/// opened, and a device that came upon a second vault keeps the secret of the first.
class VaultSecretStore {
    private static let prefix = "secret."
    private let keychainManager: KeychainManager

    init(service: String) {
        keychainManager = KeychainManager(serviceName: service, accessGroup: nil)
    }

    private static func key(for secret: VaultSecret) -> String {
        prefix + secret.id.map { String(format: "%02x", $0) }.joined()
    }

    private var keys: [String] {
        keychainManager.genericItems.allKeys().filter { $0.hasPrefix(Self.prefix) }
    }

    func all() -> [VaultSecret] {
        keys.compactMap { key in
            guard let phrase: String = try? keychainManager.genericItems.fetchItem(key: key, synchronize: false),
                  let secret = VaultSecret(phrase: phrase), Self.key(for: secret) == key else {
                return nil
            }
            return secret
        }
    }

    /// Adds the secret. Those already here stay.
    func save(_ secret: VaultSecret) throws {
        try keychainManager.genericItems.saveItem(
            item: secret.phrase, key: Self.key(for: secret), accessLevel: .whenUnlockedThisDeviceOnly, synchronize: false,
            updateWhenExists: true)
    }

    /// For a secret that no key record needs any more. Any other stays, however long ago it was used:
    /// the items it belongs to may be gone only for a while.
    func forget(_ secret: VaultSecret) {
        try? keychainManager.genericItems.deleteItem(key: Self.key(for: secret), synchronize: false)
    }

    func delete() {
        try? keychainManager.wipeKeychain()
    }
}
