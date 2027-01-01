import Foundation

/// Advert type carried in contact records (`ADV_TYPE_*` in the firmware).
/// Unknown raw values from newer firmware are preserved on `Contact.advertTypeRaw`.
public enum AdvertType: UInt8, Sendable, Equatable, CaseIterable {
    case none = 0
    case chat = 1
    case repeater = 2
    case roomServer = 3
    case sensor = 4

    public var displayName: String {
        switch self {
        case .none: "Unknown"
        case .chat: "Chat node"
        case .repeater: "Repeater"
        case .roomServer: "Room server"
        case .sensor: "Sensor"
        }
    }
}

/// One contact as stored on the companion radio, parsed from
/// `RESP_CODE_CONTACT` (0x03) or `PUSH_CODE_NEW_ADVERT` (0x8A) — both frames
/// share the layout written by `MyMesh::writeContactRespFrame`:
///
/// code, public key (32B), advert type, flags, out-path length byte,
/// out-path (64B fixed), name (32B null-padded), last-advert timestamp (u32 LE),
/// GPS latitude (i32 LE ×1e6), GPS longitude (i32 LE ×1e6), last-modified (u32 LE).
///
/// `outPathLengthByte == 0xFF` means the path back to this contact is unknown
/// (the radio will flood to reach it). Otherwise the byte is the firmware's
/// encoded path length and `outPath` holds the leading decoded bytes.
public struct Contact: Sendable, Equatable, Identifiable {
    public let publicKey: Data
    public let advertTypeRaw: UInt8
    public let flags: UInt8
    public let outPathLengthByte: UInt8
    /// Actual forward-path bytes (decoded length), empty when unknown.
    public let outPath: Data
    public let name: String
    /// Seconds since 1970 (sender's clock), 0 when never heard.
    public let lastAdvertTimestamp: UInt32
    public let latitude: Double
    public let longitude: Double
    /// Seconds since 1970 (our radio's clock). Used as the contacts `since` cursor.
    public let lastModified: UInt32

    public init(
        publicKey: Data,
        advertTypeRaw: UInt8,
        flags: UInt8,
        outPathLengthByte: UInt8,
        outPath: Data,
        name: String,
        lastAdvertTimestamp: UInt32,
        latitude: Double,
        longitude: Double,
        lastModified: UInt32
    ) {
        self.publicKey = publicKey
        self.advertTypeRaw = advertTypeRaw
        self.flags = flags
        self.outPathLengthByte = outPathLengthByte
        self.outPath = outPath
        self.name = name
        self.lastAdvertTimestamp = lastAdvertTimestamp
        self.latitude = latitude
        self.longitude = longitude
        self.lastModified = lastModified
    }

    public init(frame: CompanionFrame) throws {
        guard frame.code == CompanionResponseCode.contact.rawValue
            || frame.code == CompanionPushCode.newAdvert.rawValue
        else {
            throw CompanionClientError.unexpectedFrame(frame)
        }

        var reader = ByteReader(frame.payload)
        func need<T>(_ value: T?, _ field: String) throws -> T {
            guard let value else {
                throw CompanionClientError.malformedFrame("Contact: missing \(field)")
            }
            return value
        }

        publicKey = try need(reader.readBytes(32), "public key")
        advertTypeRaw = try need(reader.readUInt8(), "advert type")
        flags = try need(reader.readUInt8(), "flags")
        outPathLengthByte = try need(reader.readUInt8(), "out-path length")

        let pathField = try need(reader.readBytes(64), "out-path")
        if let decoded = PathLength.decode(outPathLengthByte) {
            outPath = pathField.prefix(decoded.byteCount)
        } else {
            outPath = Data()
        }

        name = try need(reader.readFixedUTF8(32), "name")
        lastAdvertTimestamp = try need(reader.readUInt32LE(), "last-advert timestamp")
        latitude = Double(try need(reader.readInt32LE(), "latitude")) / 1_000_000
        longitude = Double(try need(reader.readInt32LE(), "longitude")) / 1_000_000
        lastModified = try need(reader.readUInt32LE(), "last-modified")
    }

    public var id: Data { publicKey }

    /// Nil for advert types added by newer firmware than this client knows.
    public var advertType: AdvertType? { AdvertType(rawValue: advertTypeRaw) }

    public var publicKeyHex: String {
        publicKey.map { String(format: "%02X", $0) }.joined()
    }

    /// First 6 bytes of the public key — the prefix incoming direct
    /// messages carry, and the lookup key for `CMD_SEND_TXT_MSG`.
    public var publicKeyPrefix: Data { publicKey.prefix(6) }

    public var publicKeyPrefixHex: String {
        publicKeyPrefix.map { String(format: "%02X", $0) }.joined()
    }

    public var displayName: String {
        name.isEmpty ? "Unknown (\(publicKeyPrefixHex))" : name
    }

    /// False when `outPathLengthByte` is the 0xFF "unknown path" sentinel.
    public var hasKnownPath: Bool { outPathLengthByte != PathLength.unknownSentinel }

    /// Number of hops in the known return path, nil when unknown/invalid.
    public var hopCount: Int? {
        guard hasKnownPath else { return nil }
        return PathLength.decode(outPathLengthByte)?.hashCount
    }

    public var hasLocation: Bool { latitude != 0 || longitude != 0 }

    public var lastAdvertDate: Date? {
        lastAdvertTimestamp > 0 ? Date(timeIntervalSince1970: Double(lastAdvertTimestamp)) : nil
    }

    public var lastModifiedDate: Date? {
        lastModified > 0 ? Date(timeIntervalSince1970: Double(lastModified)) : nil
    }

    // Flag bits from `ContactInfo` (`isFav`, `isRemoteCLIAllowed`, …).
    public var isFavorite: Bool { flags & 0x01 != 0 }
    public var isRemoteCLIAllowed: Bool { flags & 0x10 != 0 }
    public var allowsTelemetryBase: Bool { flags & 0x02 != 0 }
    public var allowsTelemetryLocation: Bool { flags & 0x04 != 0 }
    public var allowsTelemetryEnvironment: Bool { flags & 0x08 != 0 }
}
