#if os(macOS)
import Foundation
import SystemConfiguration
#else
import UIKit
#endif

enum DeviceKind: String, Codable {
    case phone
    case tablet
    case mac
    case other

    /// A kind added by a newer version on another device still shows up here, without its own symbol.
    init(from decoder: Decoder) throws {
        self = DeviceKind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }
}

/// One device that has opened the vault. Each device writes only its own record.
struct DeviceRecord: Codable, Identifiable, Hashable {
    let id: UUID
    var name: String
    var kind: DeviceKind
    /// The public half of the device's key pair, as `DeviceKey` gives it. The record is sealed with the data key
    /// and with nothing else, so whoever holds that key can write any public key here.
    var publicKey: Data
    let addedAt: Date
    var lastSeenAt: Date
}

/// Marks a device as excluded. The device reads it to learn that it has to ask for the password again.
struct DeviceRevocation: Codable {
    let deviceID: UUID
    let revokedAt: Date
}

/// What a device says about itself before the user has given it a name.
struct DeviceDescription: Equatable {
    var name: String
    var kind: DeviceKind

    @MainActor
    static var current: DeviceDescription {
        #if os(macOS)
        let name = SCDynamicStoreCopyComputerName(nil, nil) as String?
        return DeviceDescription(name: name ?? "Mac", kind: .mac)
        #else
        let kind: DeviceKind = if ProcessInfo.processInfo.isiOSAppOnMac {
            .mac
        } else {
            switch UIDevice.current.userInterfaceIdiom {
                case .phone: .phone
                case .pad: .tablet
                case .mac: .mac
                default: .other
            }
        }
        return DeviceDescription(name: UIDevice.current.name, kind: kind)
        #endif
    }
}
