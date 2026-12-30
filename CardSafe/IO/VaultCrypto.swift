import CommonCrypto
import CryptoKit
import Foundation

/// A data key wrapped with a key derived from the app password and the vault's secret.
/// Stored next to the cards and notes.
struct VaultKeyRecord: Codable, Equatable {
    let id: UUID
    /// Which secret the key was wrapped with, as `VaultSecret.id` names it. A device that does not hold
    /// that secret need not try a password on the record.
    let secretID: Data
    let salt: Data
    let iterations: Int
    let wrappedKey: Data
    /// Every key this one has taken over from, directly or through the keys before it.
    /// Only whoever opens the record with the password can rely on it.
    var replaces: [UUID]? = nil
    /// How this key came to be the vault's: one step for every replacement that led to it.
    var handovers: [Handover]? = nil
}

/// One replacement of a key by another, signed with the replaced key. Checking it takes only the public half
/// of that key, which a device may keep while locked and which signs nothing. Whoever holds a replaced key
/// can sign further handovers away from it, but none away from the key that replaced it.
struct Handover: Codable, Equatable {
    /// Why one key leads to another. It is signed along with the rest.
    enum Kind: String, Codable {
        /// `to` was made to take the place of `from`, as when a device is excluded.
        case replacement
        /// `from` belonged to a vault that was set up on its own, and the vault of `to` has taken its entries over.
        /// It only holds from the higher key id to the lower one: whichever device joins two vaults signs the
        /// same step, and two joins can never lead to each other in a circle.
        case join
    }

    let from: UUID
    let to: UUID
    /// The public signing key of `to`, against which the next handover is checked.
    let successor: Data
    let signature: Data
    var kind = Kind.replacement
}

extension Handover {
    /// A handover written before there were joins names no kind and is a replacement.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        from = try container.decode(UUID.self, forKey: .from)
        to = try container.decode(UUID.self, forKey: .to)
        successor = try container.decode(Data.self, forKey: .successor)
        signature = try container.decode(Data.self, forKey: .signature)
        kind = try container.decodeIfPresent(Kind.self, forKey: .kind) ?? .replacement
    }
}

/// What the handovers say became of a key.
enum Succession: Equatable {
    case none
    /// The keys that took over one after the other, the newest last, each with its public signing key,
    /// and whether one of the steps was a join.
    case line([Successor], viaJoin: Bool)
    /// More than one key was signed in as the next. Whoever holds a replaced key can do that,
    /// and nothing tells their handover from the genuine one.
    case contested

    /// What identifies a key: its id together with its public signing key. The id alone names a record,
    /// and a record can hold any key.
    struct Successor: Codable, Equatable {
        let id: UUID
        let publicKey: Data
    }
}

/// A data key as a device holds it while unlocked.
struct DataKey {
    let id: UUID
    let key: SymmetricKey
    let identity: Succession.Successor

    init(id: UUID, key: SymmetricKey) {
        self.id = id
        self.key = key
        identity = .init(id: id, publicKey: VaultCrypto.publicKey(for: key))
    }
}

/// The key a password was stretched to, with the salt and the rounds that lead to it again.
/// It wraps nothing by itself: the vault's secret is mixed in first.
struct PasswordKey: Sendable {
    let salt: Data
    let iterations: Int
    let key: SymmetricKey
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
    /// A record states its own number of rounds, and anyone who can write to the keychain can state any.
    /// Beyond this range the number is not tried: it would stall the unlock or not fit the derivation at all.
    static let acceptedIterations = 1...10_000_000

    static func makeRecord(
        id: UUID = UUID(),
        password: String,
        secret: VaultSecret,
        dataKey: SymmetricKey,
        iterations: Int = defaultIterations,
        replaces: [UUID]? = nil,
        handovers: [Handover]? = nil) throws -> VaultKeyRecord {
            try makeRecord(
                id: id, wrappedWith: stretch(password, iterations: iterations), secret: secret, dataKey: dataKey,
                replaces: replaces, handovers: handovers)
        }

    /// The slow part of making a record. Everything after it is quick, so it can be done first
    /// and the record written without a wait in between.
    static func stretch(_ password: String, iterations: Int = defaultIterations) -> PasswordKey {
        let salt = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
        return PasswordKey(salt: salt, iterations: iterations, key: deriveKey(password: password, salt: salt, iterations: iterations))
    }

    static func makeRecord(
        id: UUID,
        wrappedWith passwordKey: PasswordKey,
        secret: VaultSecret,
        dataKey: SymmetricKey,
        replaces: [UUID]? = nil,
        handovers: [Handover]? = nil) throws -> VaultKeyRecord {
            let sealed = try AES.GCM.seal(
                dataKey.withUnsafeBytes { Data($0) }, using: wrappingKey(stretched: passwordKey.key, secret: secret),
                authenticating: authenticatedData(id: id, replaces: replaces, secretID: secret.id))
            guard let wrappedKey = sealed.combined else { throw VaultError.sealingFailed }
            return VaultKeyRecord(
                id: id, secretID: secret.id, salt: passwordKey.salt, iterations: passwordKey.iterations, wrappedKey: wrappedKey,
                replaces: replaces, handovers: handovers)
        }

    /// The key that wraps a data key. The stretched password alone does not lead to it: the secret is
    /// 256 random bits that are not stored with the record, so a record gives nothing to guess passwords against.
    private static func wrappingKey(stretched: SymmetricKey, secret: VaultSecret) -> SymmetricKey {
        let material = stretched.withUnsafeBytes { Data($0) } + secret.bytes
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: material), info: Data("CardSafe key wrapping".utf8), outputByteCount: 32)
    }

    /// The replaced keys and the secret's id are authenticated along with the id, but only the password
    /// can check that. To everybody else `replaces` is a claim anyone with access to the keychain could
    /// have written, which is why a device without the password goes by the handovers instead.
    /// Those are left out here: they carry their own signatures.
    private static func authenticatedData(id: UUID, replaces: [UUID]?, secretID: Data) -> Data {
        Data(([id] + (replaces ?? [])).map(\.uuidString).joined().utf8) + secretID
    }

    /// Returns the data key, or nil when the password or the secret does not fit this record.
    static func unwrap(_ record: VaultKeyRecord, password: String, secret: VaultSecret) -> SymmetricKey? {
        // A record of another secret is not worth the rounds.
        guard record.secretID == secret.id, acceptedIterations.contains(record.iterations) else { return nil }
        let stretched = deriveKey(password: password, salt: record.salt, iterations: record.iterations)
        guard let box = try? AES.GCM.SealedBox(combined: record.wrappedKey),
              let keyData = try? AES.GCM.open(
                box, using: wrappingKey(stretched: stretched, secret: secret),
                authenticating: authenticatedData(id: record.id, replaces: record.replaces, secretID: record.secretID)) else {
            return nil
        }
        return SymmetricKey(data: keyData)
    }

    /// Every record is tried with the secret it names, if that one is among the given.
    static func unwrapAll(_ records: [VaultKeyRecord], password: String, secrets: [VaultSecret]) -> [UUID: SymmetricKey] {
        var keys: [UUID: SymmetricKey] = [:]
        for record in records {
            guard let secret = secrets.first(where: { $0.id == record.secretID }) else { continue }
            keys[record.id] = unwrap(record, password: password, secret: secret)
        }
        return keys
    }

    // MARK: - Replaced keys

    /// The two signing keys that belong to a data key. A handover is signed with both and holds only if both
    /// signatures do: Ed25519 has stood for longer, ML-DSA-87 also stands against a quantum computer.
    private struct SigningKeys {
        private static let classicalPublicKeyLength = 32
        private static let classicalSignatureLength = 64
        private let classical: Curve25519.Signing.PrivateKey
        private let postQuantum: MLDSA87.PrivateKey

        init(for key: SymmetricKey) {
            func seed(_ purpose: String) -> Data {
                HKDF<SHA256>.deriveKey(inputKeyMaterial: key, info: Data(purpose.utf8), outputByteCount: 32)
                    .withUnsafeBytes { Data($0) }
            }
            // Any 32 bytes are a valid seed for either.
            classical = try! Curve25519.Signing.PrivateKey(rawRepresentation: seed("CardSafe handover signing"))
            postQuantum = try! MLDSA87.PrivateKey(seedRepresentation: seed("CardSafe handover signing ML-DSA-87"), publicKey: nil)
        }

        var publicKey: Data {
            classical.publicKey.rawRepresentation + postQuantum.publicKey.rawRepresentation
        }

        func signature(for data: Data) throws -> Data {
            try classical.signature(for: data) + postQuantum.signature(for: data)
        }

        static func isValid(_ signature: Data, for data: Data, publicKey: Data) -> Bool {
            guard publicKey.count > classicalPublicKeyLength, signature.count > classicalSignatureLength,
                  let classical = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey.prefix(classicalPublicKeyLength)),
                  let postQuantum = try? MLDSA87.PublicKey(rawRepresentation: publicKey.dropFirst(classicalPublicKeyLength)) else {
                return false
            }
            return classical.isValidSignature(signature.prefix(classicalSignatureLength), for: data)
                && postQuantum.isValidSignature(signature.dropFirst(classicalSignatureLength), for: data)
        }
    }

    /// What stands for a data key wherever a handover is checked. It neither signs nor leads back to the data key.
    static func publicKey(for key: SymmetricKey) -> Data {
        SigningKeys(for: key).publicKey
    }

    static func makeHandover(
        from old: UUID, key oldKey: SymmetricKey, to new: UUID, key newKey: SymmetricKey,
        kind: Handover.Kind = .replacement) throws -> Handover {
        let successor = publicKey(for: newKey)
        let signature = try SigningKeys(for: oldKey).signature(for: handoverData(from: old, to: new, successor: successor, kind: kind))
        return Handover(from: old, to: new, successor: successor, signature: signature, kind: kind)
    }

    static func succession(of id: UUID, publicKey: Data, in handovers: [Handover]) -> Succession {
        var line: [Succession.Successor] = []
        var viaJoin = false
        var seen: Set<UUID> = [id]
        var last = Succession.Successor(id: id, publicKey: publicKey)
        while true {
            var next: [(successor: Succession.Successor, kind: Handover.Kind)] = []
            for handover in handovers where handover.from == last.id && isGenuine(handover, signedBy: last.publicKey) {
                let successor = Succession.Successor(id: handover.to, publicKey: handover.successor)
                if !next.contains(where: { $0.successor == successor }) {
                    next.append((successor, handover.kind))
                }
            }
            guard next.count <= 1 else { return .contested }
            guard let step = next.first, seen.insert(step.successor.id).inserted else {
                return line.isEmpty ? .none : .line(line, viaJoin: viaJoin)
            }
            line.append(step.successor)
            viaJoin = viaJoin || step.kind == .join
            last = step.successor
        }
    }

    private static func isGenuine(_ handover: Handover, signedBy publicKey: Data) -> Bool {
        guard handover.kind != .join || precedes(handover.to, handover.from) else { return false }
        return SigningKeys.isValid(
            handover.signature,
            for: handoverData(from: handover.from, to: handover.to, successor: handover.successor, kind: handover.kind),
            publicKey: publicKey)
    }

    /// The order of key ids that decides which of two joined vaults remains.
    static func precedes(_ first: UUID, _ second: UUID) -> Bool {
        first.uuidString < second.uuidString
    }

    private static func handoverData(from old: UUID, to new: UUID, successor: Data, kind: Handover.Kind) -> Data {
        let label = switch kind {
            case .replacement: "handover"
            case .join: "join"
        }
        return Data((label + old.uuidString + new.uuidString).utf8) + successor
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
