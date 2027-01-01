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


/// Scale a Double to a wire integer, clamping into the target's range
/// (Double has no `init(clamping:)` for integer types).
private func scaledToInt32(_ value: Double, scale: Double) -> Int32 {
    let scaled = (value * scale).rounded()
    guard scaled.isFinite else { return 0 }
    let clamped = min(1_000_000_000.0, max(-1_000_000_000.0, scaled))
    return Int32(clamped)
}

private func scaledToUInt32(_ value: Double, scale: Double) -> UInt32 {
    let scaled = (value * scale).rounded()
    guard scaled.isFinite else { return 0 }
    let clamped = min(4_294_967_295.0, max(0.0, scaled))
    return UInt32(clamped)
}

/// Builders for the commands the client sends today.
/// Keep each builder byte-identical to the firmware's expectations in `MyMesh.cpp`.
public enum CompanionCommand {

    /// `CMD_APP_START`: code, 7 reserved zero bytes, then the app name.
    public static func appStart(appName: String = "SlopCore") -> Data {
        var data = Data([CompanionCommandCode.appStart.rawValue])
        data.append(Data(repeating: 0, count: 7))
        data.append(appName.data(using: .utf8) ?? Data())
        return data
    }

    /// `CMD_DEVICE_QUERY`: code + app-target protocol version.
    public static func deviceQuery(targetVersion: UInt8 = SlopCoreKit.appTargetVersion) -> Data {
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

    /// `CMD_SEND_TXT_MSG`: code, txt_type (0 = plain), attempt (0),
    /// uint32 LE timestamp, recipient public-key prefix (6B), then UTF-8 text.
    /// The firmware looks the recipient up by the 6-byte prefix and replies
    /// with `RESP_CODE_SENT`. `publicKeyPrefix` must be exactly 6 bytes.
    public static func sendTextMessage(
        publicKeyPrefix: Data,
        text: String,
        timestamp: Date,
        txtType: UInt8 = 0,
        attempt: UInt8 = 0
    ) -> Data {
        precondition(publicKeyPrefix.count == 6, "publicKeyPrefix must be 6 bytes")
        var data = Data([CompanionCommandCode.sendTextMessage.rawValue, txtType, attempt])
        data.appendLE(UInt32(clamping: Int(timestamp.timeIntervalSince1970)))
        data.append(publicKeyPrefix)
        data.append(text.data(using: .utf8) ?? Data())
        return data
    }

    /// `CMD_SEND_TXT_MSG` addressed by a full 32-byte public key
    /// (only the 6-byte prefix goes on the wire).
    public static func sendTextMessage(
        toPublicKey publicKey: Data,
        text: String,
        timestamp: Date,
        txtType: UInt8 = 0,
        attempt: UInt8 = 0
    ) -> Data {
        precondition(publicKey.count == 32, "publicKey must be 32 bytes")
        return sendTextMessage(
            publicKeyPrefix: publicKey.prefix(6),
            text: text,
            timestamp: timestamp,
            txtType: txtType,
            attempt: attempt
        )
    }

    /// `CMD_SET_CHANNEL` (50 bytes): code, channel index, name (32B
    /// null-padded), secret (16B). The 32-byte-secret variant is unsupported
    /// by the firmware. An empty name with an all-zero secret deletes the slot.
    public static func setChannel(index: UInt8, name: String, secret: Data) -> Data {
        precondition(secret.count == ChannelSecret.byteCount, "secret must be 16 bytes")
        let nameBytes = [UInt8](name.data(using: .utf8) ?? Data())
        precondition(nameBytes.count <= 32, "channel name must fit in 32 UTF-8 bytes")

        var data = Data([CompanionCommandCode.setChannel.rawValue, index])
        data.append(contentsOf: nameBytes)
        data.append(Data(repeating: 0, count: 32 - nameBytes.count))
        data.append(secret)
        return data
    }

    /// `CMD_GET_CONTACT_BY_KEY`: code + full public key (32B).
    public static func getContactByKey(_ publicKey: Data) -> Data {
        precondition(publicKey.count == 32, "publicKey must be 32 bytes")
        var data = Data([CompanionCommandCode.getContactByKey.rawValue])
        data.append(publicKey)
        return data
    }

    /// `CMD_RESET_PATH`: code + full public key (32B). Forgets the known
    /// return path so the next message to this contact floods.
    public static func resetPath(publicKey: Data) -> Data {
        precondition(publicKey.count == 32, "publicKey must be 32 bytes")
        var data = Data([CompanionCommandCode.resetPath.rawValue])
        data.append(publicKey)
        return data
    }

    /// `CMD_REMOVE_CONTACT`: code + full public key (32B).
    public static func removeContact(publicKey: Data) -> Data {
        precondition(publicKey.count == 32, "publicKey must be 32 bytes")
        var data = Data([CompanionCommandCode.removeContact.rawValue])
        data.append(publicKey)
        return data
    }

    /// `CMD_SEND_SELF_ADVERT`: code + route flag (1 = flood, 0 = zero-hop).
    public static func sendSelfAdvert(flood: Bool) -> Data {
        Data([CompanionCommandCode.sendSelfAdvert.rawValue, flood ? 1 : 0])
    }

    /// `CMD_SET_ADVERT_NAME`: code + UTF-8 name (firmware keeps ≤ 31 bytes).
    public static func setAdvertName(_ name: String) -> Data {
        var data = Data([CompanionCommandCode.setAdvertName.rawValue])
        data.append(name.data(using: .utf8) ?? Data())
        return data
    }

    /// `CMD_SET_ADVERT_LATLON`: code + latitude i32 LE (×1e6) + longitude i32 LE (×1e6).
    public static func setAdvertLatLon(latitude: Double, longitude: Double) -> Data {
        var data = Data([CompanionCommandCode.setAdvertLatLon.rawValue])
        data.appendLE(scaledToInt32(latitude, scale: 1_000_000))
        data.appendLE(scaledToInt32(longitude, scale: 1_000_000))
        return data
    }

    /// `CMD_SET_RADIO_PARAMS`: code, frequency u32 LE (MHz ×1000),
    /// bandwidth u32 LE (kHz ×1000), spreading factor, coding rate, and —
    /// only when `clientRepeat` is non-nil (firmware v9+) — a repeat flag byte.
    public static func setRadioParams(
        frequencyMHz: Double,
        bandwidthKHz: Double,
        spreadingFactor: UInt8,
        codingRate: UInt8,
        clientRepeat: Bool? = nil
    ) -> Data {
        var data = Data([CompanionCommandCode.setRadioParams.rawValue])
        data.appendLE(scaledToUInt32(frequencyMHz, scale: 1_000))
        data.appendLE(scaledToUInt32(bandwidthKHz, scale: 1_000))
        data.append(spreadingFactor)
        data.append(codingRate)
        if let clientRepeat { data.append(clientRepeat ? 1 : 0) }
        return data
    }

    /// `CMD_SET_RADIO_TX_POWER`: code + signed power byte.
    public static func setRadioTXPower(_ powerDBm: Int8) -> Data {
        Data([CompanionCommandCode.setRadioTXPower.rawValue, UInt8(bitPattern: powerDBm)])
    }

    /// `CMD_SET_TUNING_PARAMS`: code + rx-delay-base u32 LE (ms) +
    /// airtime-factor u32 LE (ms). See `TuningParams`.
    public static func setTuningParams(_ params: TuningParams) -> Data {
        var data = Data([CompanionCommandCode.setTuningParams.rawValue])
        data.appendLE(params.rxDelayBaseMillis)
        data.appendLE(params.airtimeFactorMillis)
        return data
    }

    public static func getTuningParams() -> Data {
        Data([CompanionCommandCode.getTuningParams.rawValue])
    }

    /// `CMD_SET_OTHER_PARAMS`: code + manual-add-contacts flag, then the
    /// optional v5+ fields in wire order, each present only when the fields
    /// before it are present too (missing leading fields are sent as 0):
    /// telemetry-mode bitfield, advert location policy, multi-ACKs.
    public static func setOtherParams(
        manualAddContacts: UInt8,
        telemetryMode: UInt8? = nil,
        advertLocationPolicy: UInt8? = nil,
        multiACKs: UInt8? = nil
    ) -> Data {
        var data = Data([CompanionCommandCode.setOtherParams.rawValue, manualAddContacts])
        let hasExtended = telemetryMode != nil || advertLocationPolicy != nil || multiACKs != nil
        if hasExtended {
            data.append(telemetryMode ?? 0)
            if advertLocationPolicy != nil || multiACKs != nil {
                data.append(advertLocationPolicy ?? 0)
                if let multiACKs { data.append(multiACKs) }
            }
        }
        return data
    }

    /// Packs the telemetry-mode bitfield: `(env << 4) | (loc << 2) | base`,
    /// each a 2-bit mode (see `SelfInfo.telemetryMode`).
    public static func telemetryModeBitfield(base: UInt8, location: UInt8, environment: UInt8) -> UInt8 {
        ((environment & 0x03) << 4) | ((location & 0x03) << 2) | (base & 0x03)
    }

    /// `CMD_SET_PATH_HASH_MODE`: code, reserved 0, mode (0...2).
    public static func setPathHashMode(_ mode: UInt8) -> Data {
        Data([CompanionCommandCode.setPathHashMode.rawValue, 0, mode])
    }
}
