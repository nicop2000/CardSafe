import CryptoKit
import Foundation
import KeychainManager

/// The key pair of one device. Its public half stands in the device's record, so that another device can
/// encrypt a new secret to it. X-Wing combines ML-KEM-768 with X25519 and holds as long as one of the two does,
/// so what is encrypted to it today is not opened by a quantum computer later.
struct DeviceKey {
    private static let ciphersuite = HPKE.Ciphersuite.XWingMLKEM768X25519_SHA256_AES_GCM_256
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

    /// What a device remembers of a public key it has taken note of.
    static func fingerprint(of publicKey: Data) -> Data {
        Data(SHA256.hash(data: Data("CardSafe device key".utf8) + publicKey))
    }

    static func isPublicKey(_ data: Data) -> Bool {
        (try? XWingMLKEM768X25519.PublicKey(rawRepresentation: data)) != nil
    }

    /// Anyone can seal to a public key, so an envelope says nothing about who made it.
    static func seal(_ secret: VaultSecret, for deviceID: UUID, publicKey: Data, keyID: UUID) throws -> SecretEnvelope {
        var sender = try HPKE.Sender(
            recipientKey: try XWingMLKEM768X25519.PublicKey(rawRepresentation: publicKey), ciphersuite: ciphersuite,
            info: SecretEnvelope.info(keyID: keyID, deviceID: deviceID, secretID: secret.id))
        let sealed = try sender.seal(secret.bytes)
        return SecretEnvelope(
            deviceID: deviceID, keyID: keyID, secretID: secret.id, encapsulatedKey: sender.encapsulatedKey, sealed: sealed)
    }

    /// The secret in an envelope that was sealed to this key for this device. Nil when it was sealed for
    /// another key, device, data key or secret, when anything about it was altered, or when what is inside
    /// is not the secret the envelope names.
    func open(_ envelope: SecretEnvelope, for deviceID: UUID) -> VaultSecret? {
        guard envelope.deviceID == deviceID,
              var recipient = try? HPKE.Recipient(
                privateKey: privateKey, ciphersuite: Self.ciphersuite,
                info: SecretEnvelope.info(keyID: envelope.keyID, deviceID: deviceID, secretID: envelope.secretID),
                encapsulatedKey: envelope.encapsulatedKey),
              let bytes = try? recipient.open(envelope.sealed),
              let secret = VaultSecret(bytes: bytes), secret.id == envelope.secretID else {
            return nil
        }
        return secret
    }
}

/// A new secret on its way to one device, encrypted to that device's public key. It is stored next to the
/// cards, where everybody who reaches the keychain can read, replace and delete it.
struct SecretEnvelope: Codable, Equatable {
    let deviceID: UUID
    /// The data key whose record is wrapped with the secret.
    let keyID: UUID
    let secretID: Data
    let encapsulatedKey: Data
    let sealed: Data

    /// Bound into the encryption, so an envelope opens only as what it was made for.
    fileprivate static func info(keyID: UUID, deviceID: UUID, secretID: Data) -> Data {
        Data(("CardSafe secret envelope" + keyID.uuidString + deviceID.uuidString).utf8) + secretID
    }
}

/// Keeps the device's private key in the keychain of this device only. Neither iCloud nor a backup restored
/// to another device carries it.
struct DeviceKeyStore {
    private static let key = "deviceKey"
    private let keychainManager: KeychainManager

    init(service: String) {
        keychainManager = KeychainManager(serviceName: service, accessGroup: nil)
    }

    func load() -> DeviceKey? {
        guard let stored = try? read() else { return nil }
        return try? DeviceKey(stored: stored)
    }

    /// The key of this device, made now if there is none. It throws when the key could not be read, which
    /// says nothing about whether it is there, and when a new one could not be stored: a public key whose
    /// private half is lost must not be handed out.
    func loadOrCreate() throws -> DeviceKey {
        try Self.loadOrCreate(read: read) { key in
            try keychainManager.genericItems.saveItem(
                item: key.stored, key: Self.key, accessLevel: .whenUnlockedThisDeviceOnly, synchronize: false,
                updateWhenExists: true)
        }
    }

    private func read() throws -> Data {
        try keychainManager.genericItems.fetchItem(key: Self.key, synchronize: false)
    }

    /// A new key is made in two cases only: none is stored, or what is stored is not a key and never will be.
    /// A read that fails for any other reason leaves the stored key alone: it may be readable the next time,
    /// and replacing it would lose what was sealed to it.
    static func loadOrCreate(read: () throws -> Data, store: (DeviceKey) throws -> Void) throws -> DeviceKey {
        var stored: Data?
        do {
            stored = try read()
        } catch KeychainError.itemNotFound {
        } catch is DecodingError {
        }
        if let stored, let key = try? DeviceKey(stored: stored) {
            return key
        }
        let key = try DeviceKey()
        try store(key)
        return key
    }

    func delete() {
        try? keychainManager.wipeKeychain()
    }
}
