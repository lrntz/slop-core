import Foundation

/// One companion-protocol frame: a single code byte plus type-specific payload.
///
/// Frames carry no length field — on BLE the GATT operation boundary delimits
/// them, and every field is either fixed-size or "rest of frame".
public struct CompanionFrame: Sendable, Equatable {
    public let code: UInt8
    /// Bytes after the code byte.
    public let payload: Data

    public init(code: UInt8, payload: Data) {
        self.code = code
        self.payload = payload
    }

    /// Decode a raw frame (e.g. one BLE notification). Nil if empty.
    public init?(data: Data) {
        guard let first = data.first else { return nil }
        self.code = first
        self.payload = data.dropFirst()
    }

    public var data: Data {
        var result = Data([code])
        result.append(payload)
        return result
    }

    /// Push notifications have the high bit set (0x80…0xFF).
    public var isPush: Bool { code & 0x80 != 0 }
}

// MARK: - Little-endian builders

extension Data {
    mutating func appendLE(_ value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
    }

    mutating func appendLE(_ value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 24) & 0xFF))
    }

    mutating func appendLE(_ value: Int32) {
        appendLE(UInt32(bitPattern: value))
    }
}

/// Builders for the commands the client sends today.
/// Keep each builder byte-identical to the firmware's expectations in `MyMesh.cpp`.
public enum CompanionCommand {

    /// `CMD_APP_START`: code, 7 reserved zero bytes, then the app name.
    public static func appStart(appName: String = "MeshCoreMac") -> Data {
        var data = Data([CompanionCommandCode.appStart.rawValue])
        data.append(Data(repeating: 0, count: 7))
        data.append(appName.data(using: .utf8) ?? Data())
        return data
    }

    /// `CMD_DEVICE_QUERY`: code + app-target protocol version.
    public static func deviceQuery(targetVersion: UInt8 = MeshCoreKit.appTargetVersion) -> Data {
        Data([CompanionCommandCode.deviceQuery.rawValue, targetVersion])
    }

    /// `CMD_SET_DEVICE_TIME`: code + uint32 LE seconds since 1970.
    /// Firmware rejects times earlier than its current RTC.
    public static func setDeviceTime(_ date: Date) -> Data {
        var data = Data([CompanionCommandCode.setDeviceTime.rawValue])
        data.appendLE(UInt32(clamping: Int(date.timeIntervalSince1970)))
        return data
    }

    public static func getDeviceTime() -> Data {
        Data([CompanionCommandCode.getDeviceTime.rawValue])
    }

    public static func getBatteryAndStorage() -> Data {
        Data([CompanionCommandCode.getBatteryAndStorage.rawValue])
    }

    /// `CMD_GET_CONTACTS` with optional `since` cursor (uint32 LE) for efficient sync.
    public static func getContacts(since: UInt32? = nil) -> Data {
        var data = Data([CompanionCommandCode.getContacts.rawValue])
        if let since { data.appendLE(since) }
        return data
    }

    public static func getChannel(index: UInt8) -> Data {
        Data([CompanionCommandCode.getChannel.rawValue, index])
    }

    public static func syncNextMessage() -> Data {
        Data([CompanionCommandCode.syncNextMessage.rawValue])
    }

    /// `CMD_SEND_CHANNEL_TXT_MSG`: code, txt_type (0 = plain), channel index,
    /// uint32 LE timestamp, then UTF-8 text. Firmware replies with PACKET_OK.
    public static func sendChannelText(channelIndex: UInt8, text: String, timestamp: Date) -> Data {
        var data = Data([CompanionCommandCode.sendChannelTextMessage.rawValue, 0, channelIndex])
        data.appendLE(UInt32(clamping: Int(timestamp.timeIntervalSince1970)))
        data.append(text.data(using: .utf8) ?? Data())
        return data
    }
}
