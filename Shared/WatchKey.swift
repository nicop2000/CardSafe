import CryptoKit
import Foundation

/// The key pair of the watch. Its private half never leaves the watch, and the iPhone seals to its public
/// half what the watch may read. X-Wing combines ML-KEM-768 with X25519 and holds as long as one of the two does.
struct WatchKey {
    fileprivate static let ciphersuite = HPKE.Ciphersuite.XWingMLKEM768X25519_SHA256_AES_GCM_256
    private let privateKey: XWingMLKEM768X25519.PrivateKey

    init() throws {
        privateKey = try .generate()
    }

    init(stored: Data) throws {
        privateKey = try .init(integrityCheckedRepresentation: stored)
    }

    var stored: Data {
        privateKey.integrityCheckedRepresentation
    }

    var publicKey: Data {
        privateKey.publicKey.rawRepresentation
    }

    var fingerprint: Data {
        Self.fingerprint(of: publicKey)
    }

    /// What the iPhone and the watch name a watch key by.
    static func fingerprint(of publicKey: Data) -> Data {
        Data(SHA256.hash(data: Data("CardSafe watch key".utf8) + publicKey))
    }

    static func isPublicKey(_ data: Data) -> Bool {
        (try? XWingMLKEM768X25519.PublicKey(rawRepresentation: data)) != nil
    }

    /// What was sealed to this key as exactly this. Nil when it was sealed to another key or as something else:
    /// as another entry, or as the list.
    func open(_ copy: WatchCopy, as purpose: WatchCopy.Purpose) -> Data? {
        guard var recipient = try? HPKE.Recipient(
            privateKey: privateKey, ciphersuite: Self.ciphersuite,
            info: WatchCopy.info(purpose, keyFingerprint: fingerprint), encapsulatedKey: copy.encapsulatedKey) else {
            return nil
        }
        return try? recipient.open(copy.sealed)
    }
}

/// Something the iPhone has sealed for the watch. The iPhone cannot open it again.
struct WatchCopy: Codable, Equatable {
    enum Purpose {
        case list
        case entry(id: String)
    }

    let encapsulatedKey: Data
    let sealed: Data

    init(sealing plaintext: Data, as purpose: Purpose, for publicKey: Data) throws {
        var sender = try HPKE.Sender(
            recipientKey: try XWingMLKEM768X25519.PublicKey(rawRepresentation: publicKey), ciphersuite: WatchKey.ciphersuite,
            info: Self.info(purpose, keyFingerprint: WatchKey.fingerprint(of: publicKey)))
        sealed = try sender.seal(plaintext)
        encapsulatedKey = sender.encapsulatedKey
    }

    /// Bound into the encryption, so a copy opens only as what it was made for. The fingerprint has a fixed
    /// length and the id comes last, so no two purposes give the same bytes.
    static func info(_ purpose: Purpose, keyFingerprint: Data) -> Data {
        switch purpose {
            case .list: Data("CardSafe watch list".utf8) + keyFingerprint
            case .entry(let id): Data("CardSafe watch entry".utf8) + keyFingerprint + Data(id.utf8)
        }
    }
}
