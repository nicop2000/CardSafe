import CommonCrypto
import CryptoKit
import Foundation

/// A data key wrapped with a key derived from the app password. Stored next to the cards and notes.
struct VaultKeyRecord: Codable, Equatable {
    let id: UUID
    let salt: Data
    let iterations: Int
    let wrappedKey: Data
    /// Every key this one has taken over from, directly or through the keys before it.
    /// Only whoever opens the record with the password can rely on it.
    var replaces: [UUID]? = nil
    /// How this key came to be the vault's: one step for every replacement that led to it.
    var handovers: [Handover]? = nil
}

/// One replacement of a key by another, made with the replaced key. A device that holds that key,
/// or remembers its handover key, can check the step without knowing the new password, and nobody
/// who lacks the replaced key can make one. Each step unlocks the check of the next.
struct Handover: Codable, Equatable {
    let from: UUID
    let to: UUID
    /// The handover key of `to`, sealed with the handover key of `from`.
    let sealed: Data
}

/// A replaced data key, sealed with the key that replaced it. Whoever holds the new key can still read
/// what a device that was behind on sync saved with the old one.
struct RetiredKey: Codable {
    let keyID: UUID
    let sealedBy: UUID
    let retiredAt: Date
    let wrappedKey: Data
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
        replaces: [UUID]? = nil,
        handovers: [Handover]? = nil) throws -> VaultKeyRecord {
            let salt = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
            let wrappingKey = deriveKey(password: password, salt: salt, iterations: iterations)
            let sealed = try AES.GCM.seal(
                dataKey.withUnsafeBytes { Data($0) }, using: wrappingKey, authenticating: authenticatedData(id: id, replaces: replaces))
            guard let wrappedKey = sealed.combined else { throw VaultError.sealingFailed }
            return VaultKeyRecord(
                id: id, salt: salt, iterations: iterations, wrappedKey: wrappedKey, replaces: replaces, handovers: handovers)
        }

    /// The replaced keys are authenticated along with the id, but only the password can check that.
    /// To everybody else `replaces` is a claim anyone with access to the keychain could have written,
    /// which is why a device without the password goes by the handovers instead.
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

    // MARK: - Replaced keys

    /// What stands for a data key wherever a handover is made or checked. It cannot be turned back into the data key,
    /// so a device may keep it to recognize its vault while locked.
    static func handoverKey(for key: SymmetricKey) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: key, info: Data("CardSafe handover".utf8), outputByteCount: 32)
    }

    static func makeHandover(from old: UUID, key oldKey: SymmetricKey, to new: UUID, key newKey: SymmetricKey) throws -> Handover {
        let sealed = try AES.GCM.seal(
            handoverKey(for: newKey).withUnsafeBytes { Data($0) }, using: handoverKey(for: oldKey),
            authenticating: handoverData(from: old, to: new))
        guard let combined = sealed.combined else { throw VaultError.sealingFailed }
        return Handover(from: old, to: new, sealed: combined)
    }

    /// The keys that took over from the given one, step by step, each with its handover key.
    /// Empty when no genuine handover starts at it.
    static func successors(of id: UUID, handoverKey: SymmetricKey, in handovers: [Handover]) -> [UUID: SymmetricKey] {
        var found: [UUID: SymmetricKey] = [:]
        var open = [(id: id, key: handoverKey)]
        while let step = open.popLast() {
            for handover in handovers where handover.from == step.id && handover.to != id && found[handover.to] == nil {
                guard let box = try? AES.GCM.SealedBox(combined: handover.sealed),
                      let next = try? AES.GCM.open(
                        box, using: step.key, authenticating: handoverData(from: handover.from, to: handover.to)) else {
                    continue
                }
                found[handover.to] = SymmetricKey(data: next)
                open.append((handover.to, SymmetricKey(data: next)))
            }
        }
        return found
    }

    private static func handoverData(from old: UUID, to new: UUID) -> Data {
        Data(("handover" + old.uuidString + new.uuidString).utf8)
    }

    static func retire(_ key: SymmetricKey, id: UUID, at date: Date, sealedBy: UUID, sealer: SymmetricKey) throws -> RetiredKey {
        let sealed = try AES.GCM.seal(
            key.withUnsafeBytes { Data($0) }, using: sealer, authenticating: retirementData(id: id, sealedBy: sealedBy, at: date))
        guard let combined = sealed.combined else { throw VaultError.sealingFailed }
        return RetiredKey(keyID: id, sealedBy: sealedBy, retiredAt: date, wrappedKey: combined)
    }

    /// Returns the replaced key, or nil when `sealer` did not seal this item or anything about it was altered.
    static func open(_ retired: RetiredKey, with sealer: SymmetricKey) -> SymmetricKey? {
        guard let box = try? AES.GCM.SealedBox(combined: retired.wrappedKey),
              let keyData = try? AES.GCM.open(
                box, using: sealer,
                authenticating: retirementData(id: retired.keyID, sealedBy: retired.sealedBy, at: retired.retiredAt)) else {
            return nil
        }
        return SymmetricKey(data: keyData)
    }

    /// The date is part of it, so the time a replaced key stays accepted cannot be stretched.
    private static func retirementData(id: UUID, sealedBy: UUID, at date: Date) -> Data {
        Data(("retired" + id.uuidString + sealedBy.uuidString + String(date.timeIntervalSinceReferenceDate.bitPattern)).utf8)
    }

    // MARK: - Items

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
