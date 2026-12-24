import CommonCrypto
import CryptoKit
import Foundation

/// A data key wrapped with a key derived from the app password. Stored next to the cards and notes.
struct VaultKeyRecord: Codable, Equatable {
    let id: UUID
    let salt: Data
    let iterations: Int
    let wrappedKey: Data
    /// The keys this one takes over from. Until their records are gone, a rotation is still under way.
    var replaces: [UUID]? = nil
}

/// One card or note as it is stored: encrypted with the data key named by `keyID`.
struct EncryptedCard: Codable {
    let keyID: UUID
    let sealed: Data
}

enum VaultCrypto {
    static let defaultIterations = 600_000

    static func makeRecord(
        id: UUID = UUID(),
        password: String,
        dataKey: SymmetricKey,
        iterations: Int = defaultIterations,
        replaces: [UUID]? = nil) throws -> VaultKeyRecord {
            let salt = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
            let wrappingKey = deriveKey(password: password, salt: salt, iterations: iterations)
            let sealed = try AES.GCM.seal(
                dataKey.withUnsafeBytes { Data($0) }, using: wrappingKey, authenticating: authenticatedData(id: id, replaces: replaces))
            guard let wrappedKey = sealed.combined else { throw VaultError.sealingFailed }
            return VaultKeyRecord(id: id, salt: salt, iterations: iterations, wrappedKey: wrappedKey, replaces: replaces)
        }

    /// The replaced keys are authenticated along with the id, so nobody without the password can declare a key replaced.
    private static func authenticatedData(id: UUID, replaces: [UUID]?) -> Data {
        Data(([id] + (replaces ?? [])).map(\.uuidString).joined().utf8)
    }

    /// Returns the data key, or nil when the password does not fit this record.
    static func unwrap(_ record: VaultKeyRecord, password: String) -> SymmetricKey? {
        let wrappingKey = deriveKey(password: password, salt: record.salt, iterations: record.iterations)
        guard let box = try? AES.GCM.SealedBox(combined: record.wrappedKey),
              let keyData = try? AES.GCM.open(box, using: wrappingKey, authenticating: authenticatedData(id: record.id, replaces: record.replaces)) else {
            return nil
        }
        return SymmetricKey(data: keyData)
    }

    static func unwrapAll(_ records: [VaultKeyRecord], password: String) -> [UUID: SymmetricKey] {
        var keys: [UUID: SymmetricKey] = [:]
        for record in records {
            keys[record.id] = unwrap(record, password: password)
        }
        return keys
    }

    static func seal<Item: Encodable & Identifiable>(_ item: Item, keyID: UUID, key: SymmetricKey) throws -> EncryptedCard
    where Item.ID == String {
        try seal(item, id: item.id, keyID: keyID, key: key)
    }

    static func seal<Item: Encodable>(_ item: Item, id: String, keyID: UUID, key: SymmetricKey) throws -> EncryptedCard {
        try seal(plaintext: try JSONEncoder().encode(item), id: id, keyID: keyID, key: key)
    }

    private static func seal(plaintext: Data, id: String, keyID: UUID, key: SymmetricKey) throws -> EncryptedCard {
        let sealed = try AES.GCM.seal(plaintext, using: key, authenticating: Data(id.utf8))
        guard let combined = sealed.combined else { throw VaultError.sealingFailed }
        return EncryptedCard(keyID: keyID, sealed: combined)
    }

    /// The item id is authenticated, so a ciphertext cannot be moved to another item's slot.
    static func open<Item: Decodable>(_ encrypted: EncryptedCard, id: String, key: SymmetricKey) throws -> Item {
        try JSONDecoder().decode(Item.self, from: try plaintext(of: encrypted, id: id, key: key))
    }

    /// Moves an item to another key without needing to know what kind of item it is.
    static func reseal(_ encrypted: EncryptedCard, id: String, from oldKey: SymmetricKey, to keyID: UUID, key: SymmetricKey) throws -> EncryptedCard {
        try seal(plaintext: try plaintext(of: encrypted, id: id, key: oldKey), id: id, keyID: keyID, key: key)
    }

    private static func plaintext(of encrypted: EncryptedCard, id: String, key: SymmetricKey) throws -> Data {
        let box = try AES.GCM.SealedBox(combined: encrypted.sealed)
        return try AES.GCM.open(box, using: key, authenticating: Data(id.utf8))
    }

    /// The unsalted SHA-512 hash that versions before the encrypted vault stored. Only used to migrate.
    static func legacyHash(_ password: String) -> String {
        SHA512.hash(data: Data(password.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func deriveKey(password: String, salt: Data, iterations: Int) -> SymmetricKey {
        var derived = [UInt8](repeating: 0, count: 32)
        let status = salt.withUnsafeBytes { saltBytes in
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2),
                password, password.utf8.count,
                saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                UInt32(iterations),
                &derived, derived.count)
        }
        precondition(status == kCCSuccess, "PBKDF2 failed with \(status)")
        return SymmetricKey(data: derived)
    }
}

enum VaultError: Error {
    case sealingFailed
    case locked
}
