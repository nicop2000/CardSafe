import CryptoKit
import Foundation
import KeychainManager

/// A random secret that takes part in wrapping the data key. It is made together with the vault and
/// never enters iCloud: a device has it because it made the vault or because the user showed it the code.
/// Whoever gets hold of the synced items alone has nothing to try passwords against.
struct VaultSecret: Equatable, Sendable {
    private static let byteCount = 32
    private static let codePrefix = "CSK1"
    private static let checksumLength = 3

    let bytes: Data

    init() {
        bytes = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    /// Names the secret in a key record, where everybody can read it. It tells which secret a record
    /// was wrapped with and gives nothing of the secret away.
    var id: Data {
        digest(for: "CardSafe secret id", length: 8)
    }

    /// The secret as a person can copy it: a version prefix, then the secret and a checksum in
    /// Crockford's Base32, in groups of four.
    var code: String {
        let body = CrockfordBase32.encode(bytes + checksum)
        let groups = stride(from: 0, to: body.count, by: 4).map { body.dropFirst($0).prefix(4) }
        return ([Self.codePrefix[...]] + groups).joined(separator: "-")
    }

    /// Reads a code however it was typed or scanned. Nil when it is not a code or a character is wrong:
    /// the checksum catches that here, before the secret is tried on anything.
    init?(code: String) {
        let symbols = CrockfordBase32.normalized(code)
        guard symbols.hasPrefix(Self.codePrefix),
              let decoded = CrockfordBase32.decode(symbols.dropFirst(Self.codePrefix.count)),
              decoded.count == Self.byteCount + Self.checksumLength else {
            return nil
        }
        bytes = Data(decoded.prefix(Self.byteCount))
        guard checksum == decoded.suffix(Self.checksumLength) else { return nil }
    }

    private var checksum: Data {
        digest(for: "CardSafe secret code", length: Self.checksumLength)
    }

    private func digest(for purpose: String, length: Int) -> Data {
        Data(SHA256.hash(data: Data(purpose.utf8) + bytes).prefix(length))
    }
}

/// Base32 as Douglas Crockford laid it out: no I, L, O or U, so that nothing read aloud or copied by hand
/// can be taken for something else.
enum CrockfordBase32 {
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    private static let lookAlikes: [Character: Character] = ["O": "0", "I": "1", "L": "1"]

    /// Upper case, without spaces, line breaks and dashes, and with the letters the alphabet leaves out
    /// read as the digits they look like.
    static func normalized(_ text: String) -> String {
        String(text.uppercased().filter { !$0.isWhitespace && $0 != "-" }.map { lookAlikes[$0] ?? $0 })
    }

    static func encode(_ data: Data) -> String {
        var text = ""
        var buffer = 0
        var bits = 0
        for byte in data {
            buffer = (buffer << 8 | Int(byte)) & 0xFFF
            bits += 8
            while bits >= 5 {
                bits -= 5
                text.append(alphabet[buffer >> bits & 31])
            }
        }
        if bits > 0 {
            text.append(alphabet[buffer << (5 - bits) & 31])
        }
        return text
    }

    /// Nil when a character is not in the alphabet, or when the end holds more than the padding of the last byte.
    static func decode(_ text: some StringProtocol) -> Data? {
        var data = Data()
        var buffer = 0
        var bits = 0
        for character in text {
            guard let value = alphabet.firstIndex(of: character) else { return nil }
            buffer = (buffer << 5 | value) & 0xFFF
            bits += 5
            if bits >= 8 {
                bits -= 8
                data.append(UInt8(buffer >> bits & 0xFF))
            }
        }
        guard bits < 5, buffer & ((1 << bits) - 1) == 0 else { return nil }
        return data
    }
}

/// Keeps the secret in the keychain of this device only. Neither iCloud nor a backup restored to another
/// device carries it, and it stays when the app is deleted and installed again.
struct VaultSecretStore {
    private static let key = "secret"
    private let keychainManager: KeychainManager

    init(service: String) {
        keychainManager = KeychainManager(serviceName: service, accessGroup: nil)
    }

    func load() -> VaultSecret? {
        guard let code: String = try? keychainManager.genericItems.fetchItem(key: Self.key, synchronize: false) else {
            return nil
        }
        return VaultSecret(code: code)
    }

    func save(_ secret: VaultSecret) throws {
        try keychainManager.genericItems.saveItem(
            item: secret.code, key: Self.key, accessLevel: .whenUnlockedThisDeviceOnly, synchronize: false, updateWhenExists: true)
    }

    func delete() {
        try? keychainManager.wipeKeychain()
    }
}
