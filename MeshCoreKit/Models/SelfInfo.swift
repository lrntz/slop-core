import Foundation

/// Parsed `PACKET_SELF_INFO` (0x05), the reply to `CMD_APP_START`.
///
/// Layout: code, advert type, TX power (dBm, signed), max TX power (signed),
/// public key (32B), latitude (i32 LE ×1e6), longitude (i32 LE ×1e6),
/// multi-ACKs, advert location policy, telemetry mode bitfield,
/// manual-add-contacts flag, radio frequency (u32 LE ÷1000 = MHz),
/// bandwidth (u32 LE ÷1000 = kHz), spreading factor, coding rate,
/// then the node name as the rest of the frame.
public struct SelfInfo: Sendable, Equatable {
    public let advertType: UInt8
    public let txPowerDBm: Int8
    public let maxTXPowerDBm: Int8
    public let publicKey: Data
    public let latitude: Double
    public let longitude: Double
    public let multiACKs: UInt8
    public let advertLocationPolicy: UInt8
    /// Bitfield: (env << 4) | (location << 2) | base. Decoded by callers that need it.
    public let telemetryMode: UInt8
    public let manualAddContacts: Bool
    public let radioFrequencyMHz: Double
    public let radioBandwidthKHz: Double
    public let spreadingFactor: UInt8
    public let codingRate: UInt8
    public let nodeName: String

    public var publicKeyHex: String {
        publicKey.map { String(format: "%02X", $0) }.joined()
    }

    /// Advert type 1 = chat node in current firmware. 0 is reserved/unset.
    public var isChatNode: Bool { advertType == 1 }

    public init(frame: CompanionFrame) throws {
        guard frame.code == CompanionResponseCode.selfInfo.rawValue else {
            throw CompanionClientError.unexpectedFrame(frame)
        }

        var reader = ByteReader(frame.payload)
        func need<T>(_ value: T?, _ field: String) throws -> T {
            guard let value else {
                throw CompanionClientError.malformedFrame("SelfInfo: missing \(field)")
            }
            return value
        }

        advertType = try need(reader.readUInt8(), "advert type")
        txPowerDBm = try need(reader.readInt8(), "TX power")
        maxTXPowerDBm = try need(reader.readInt8(), "max TX power")
        publicKey = try need(reader.readBytes(32), "public key")
        latitude = Double(try need(reader.readInt32LE(), "latitude")) / 1_000_000
        longitude = Double(try need(reader.readInt32LE(), "longitude")) / 1_000_000
        multiACKs = try need(reader.readUInt8(), "multi-ACKs")
        advertLocationPolicy = try need(reader.readUInt8(), "location policy")
        telemetryMode = try need(reader.readUInt8(), "telemetry mode")
        manualAddContacts = try need(reader.readUInt8(), "manual-add flag") != 0
        radioFrequencyMHz = Double(try need(reader.readUInt32LE(), "frequency")) / 1_000
        radioBandwidthKHz = Double(try need(reader.readUInt32LE(), "bandwidth")) / 1_000
        spreadingFactor = try need(reader.readUInt8(), "spreading factor")
        codingRate = try need(reader.readUInt8(), "coding rate")
        nodeName = String(decoding: reader.readRest(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
