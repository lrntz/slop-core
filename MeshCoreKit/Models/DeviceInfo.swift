import Foundation

/// Parsed `PACKET_DEVICE_INFO` (0x0D), the reply to `CMD_DEVICE_QUERY`.
///
/// Layout (firmware v3+ fields in parentheses; all multi-byte values LE):
/// code, firmware version, (maxContacts÷2, maxChannels, BLE PIN,
/// build date 12B, model 40B, version 20B), client-repeat flag?, path-hash mode?
///
/// Security: the frame also carries the device's BLE PIN. It is deliberately
/// skipped during parsing — never stored, shown, or logged by this layer.
public struct DeviceInfo: Sendable, Equatable {
    public let firmwareVersionCode: UInt8
    /// Nil on firmware < v3.
    public let maxContacts: Int?
    /// Nil on firmware < v3.
    public let maxChannels: Int?
    public let firmwareBuildDate: String
    public let manufacturerModel: String
    public let firmwareVersion: String
    /// Firmware v9+. Nil when absent.
    public let clientRepeatEnabled: Bool?
    /// Firmware v10+. Nil when absent.
    public let pathHashMode: UInt8?

    public init(frame: CompanionFrame) throws {
        guard frame.code == CompanionResponseCode.deviceInfo.rawValue else {
            throw CompanionClientError.unexpectedFrame(frame)
        }

        var reader = ByteReader(frame.payload)
        guard let versionCode = reader.readUInt8() else {
            throw CompanionClientError.malformedFrame("DeviceInfo: missing firmware version")
        }
        firmwareVersionCode = versionCode

        guard versionCode >= 3 else {
            // Pre-v3 firmware sends nothing beyond the version byte we know of.
            maxContacts = nil
            maxChannels = nil
            firmwareBuildDate = ""
            manufacturerModel = ""
            firmwareVersion = ""
            clientRepeatEnabled = nil
            pathHashMode = nil
            return
        }

        guard let maxContactsRaw = reader.readUInt8(),
              let channels = reader.readUInt8()
        else {
            throw CompanionClientError.malformedFrame("DeviceInfo: truncated limits")
        }
        maxContacts = Int(maxContactsRaw) * 2
        maxChannels = Int(channels)

        // BLE PIN (4 bytes) — intentionally discarded, see type comment.
        guard reader.readBytes(4) != nil else {
            throw CompanionClientError.malformedFrame("DeviceInfo: truncated PIN field")
        }
        guard let build = reader.readFixedUTF8(12),
              let model = reader.readFixedUTF8(40),
              let version = reader.readFixedUTF8(20)
        else {
            throw CompanionClientError.malformedFrame("DeviceInfo: truncated strings")
        }
        firmwareBuildDate = build
        manufacturerModel = model
        firmwareVersion = version

        clientRepeatEnabled = reader.readUInt8().map { $0 != 0 }
        pathHashMode = reader.readUInt8()
    }
}
