import Foundation

/// Text framing types on the wire (`TXT_TYPE_*` in `TxtDataHelpers.h`).
public enum TextMessageType: UInt8, Sendable, Equatable, CaseIterable {
    case plain = 0
    case cliData = 1
    case signedPlain = 2
    case cliCommand = 3
}

/// How an incoming message was routed to this radio.
///
/// In queued message frames the firmware writes the packet's encoded path
/// length when it arrived via flood routing, or `0xFF` when it arrived via a
/// direct route (`MyMesh::queueMessage` / `onChannelMessageRecv`).
public enum MessageRoute: Sendable, Equatable {
    case direct
    case flooded(hops: Int)

    /// Decode the path-length byte of a queued message frame: 0xFF means the
    /// packet arrived via a direct route; anything else is the encoded flood
    /// path length whose low 6 bits are the hop count.
    static func decode(pathLengthByte: UInt8) -> MessageRoute {
        if pathLengthByte == PathLength.unknownSentinel { return .direct }
        return .flooded(hops: Int(pathLengthByte & 63))
    }

    public var hopCount: Int? {
        switch self {
        case .direct: nil
        case .flooded(let hops): hops
        }
    }
}

/// Parsed `RESP_CODE_CONTACT_MSG_RECV` (0x07) / `…_V3` (0x10) frames — the
/// replies to `CMD_SYNC_NEXT_MESSAGE` for direct messages.
///
/// Legacy layout: code, key prefix (6B), path-length byte, txt type,
/// timestamp (u32 LE), [signature prefix (4B) when txt type is signed], text.
/// V3 inserts SNR (i8 ×4) + 2 reserved bytes after the code.
public struct ContactMessage: Sendable, Equatable {
    public let publicKeyPrefix: Data
    public let pathLengthByte: UInt8
    public let txtTypeRaw: UInt8
    public let timestamp: Date
    /// `sender_timestamp` exactly as sent.
    public let timestampSeconds: UInt32
    public let snrDB: Double?
    /// Present only for signed messages (`txtType == .signedPlain`):
    /// the 4-byte sender prefix the firmware inserts before the text.
    public let signaturePrefix: Data?
    public let text: String

    public let isV3: Bool

    public init(frame: CompanionFrame) throws {
        let isV3: Bool
        switch frame.code {
        case CompanionResponseCode.contactMessageReceived.rawValue: isV3 = false
        case CompanionResponseCode.contactMessageReceivedV3.rawValue: isV3 = true
        default: throw CompanionClientError.unexpectedFrame(frame)
        }
        self.isV3 = isV3

        var reader = ByteReader(frame.payload)
        func need<T>(_ value: T?, _ field: String) throws -> T {
            guard let value else {
                throw CompanionClientError.malformedFrame("ContactMessage: missing \(field)")
            }
            return value
        }

        if isV3 {
            snrDB = Double(try need(reader.readInt8(), "SNR")) / 4
            _ = try need(reader.readBytes(2), "reserved bytes")
        } else {
            snrDB = nil
        }

        publicKeyPrefix = try need(reader.readBytes(6), "public-key prefix")
        pathLengthByte = try need(reader.readUInt8(), "path length")
        txtTypeRaw = try need(reader.readUInt8(), "txt type")
        timestampSeconds = try need(reader.readUInt32LE(), "timestamp")
        timestamp = Date(timeIntervalSince1970: Double(timestampSeconds))

        if txtTypeRaw == TextMessageType.signedPlain.rawValue {
            signaturePrefix = try need(reader.readBytes(4), "signature prefix")
        } else {
            signaturePrefix = nil
        }

        text = String(decoding: reader.readRest(), as: UTF8.self)
    }

    public var txtType: TextMessageType? { TextMessageType(rawValue: txtTypeRaw) }
    public var route: MessageRoute { .decode(pathLengthByte: pathLengthByte) }
}

/// Parsed `RESP_CODE_CHANNEL_MSG_RECV` (0x08) / `…_V3` (0x11) frames.
///
/// Legacy layout: code, channel index, path-length byte, txt type,
/// timestamp (u32 LE), text. V3 inserts SNR (i8 ×4) + 2 reserved bytes
/// after the code.
public struct ChannelMessage: Sendable, Equatable {
    public let channelIndex: UInt8
    public let pathLengthByte: UInt8
    public let txtTypeRaw: UInt8
    public let timestamp: Date
    public let timestampSeconds: UInt32
    public let snrDB: Double?
    public let text: String

    public let isV3: Bool

    public init(frame: CompanionFrame) throws {
        let isV3: Bool
        switch frame.code {
        case CompanionResponseCode.channelMessageReceived.rawValue: isV3 = false
        case CompanionResponseCode.channelMessageReceivedV3.rawValue: isV3 = true
        default: throw CompanionClientError.unexpectedFrame(frame)
        }
        self.isV3 = isV3

        var reader = ByteReader(frame.payload)
        func need<T>(_ value: T?, _ field: String) throws -> T {
            guard let value else {
                throw CompanionClientError.malformedFrame("ChannelMessage: missing \(field)")
            }
            return value
        }

        if isV3 {
            snrDB = Double(try need(reader.readInt8(), "SNR")) / 4
            _ = try need(reader.readBytes(2), "reserved bytes")
        } else {
            snrDB = nil
        }

        channelIndex = try need(reader.readUInt8(), "channel index")
        pathLengthByte = try need(reader.readUInt8(), "path length")
        txtTypeRaw = try need(reader.readUInt8(), "txt type")
        timestampSeconds = try need(reader.readUInt32LE(), "timestamp")
        timestamp = Date(timeIntervalSince1970: Double(timestampSeconds))
        text = String(decoding: reader.readRest(), as: UTF8.self)
    }

    public var txtType: TextMessageType? { TextMessageType(rawValue: txtTypeRaw) }
    public var route: MessageRoute { .decode(pathLengthByte: pathLengthByte) }
}

/// Parsed `RESP_CODE_CHANNEL_DATA_RECV` (0x1B): a binary channel datagram.
///
/// Layout: code, SNR (i8 ×4), 2 reserved bytes, channel index, path-length
/// byte, data type (u16 LE), data length (u8), payload. Path bytes themselves
/// are not forwarded by the firmware. On receive, `0xFF` here means the
/// datagram arrived via a direct route (inverted vs. the send direction).
public struct ChannelDataMessage: Sendable, Equatable {
    public let snrDB: Double
    public let channelIndex: UInt8
    public let pathLengthByte: UInt8
    public let dataType: UInt16
    public let payload: Data

    public init(frame: CompanionFrame) throws {
        guard frame.code == CompanionResponseCode.channelDataReceived.rawValue else {
            throw CompanionClientError.unexpectedFrame(frame)
        }
        var reader = ByteReader(frame.payload)
        func need<T>(_ value: T?, _ field: String) throws -> T {
            guard let value else {
                throw CompanionClientError.malformedFrame("ChannelDataMessage: missing \(field)")
            }
            return value
        }

        snrDB = Double(try need(reader.readInt8(), "SNR")) / 4
        _ = try need(reader.readBytes(2), "reserved bytes")
        channelIndex = try need(reader.readUInt8(), "channel index")
        pathLengthByte = try need(reader.readUInt8(), "path length")
        dataType = try need(reader.readUInt16LE(), "data type")
        let length = Int(try need(reader.readUInt8(), "payload length"))
        payload = try need(reader.readBytes(length), "payload")
    }

    public var route: MessageRoute { .decode(pathLengthByte: pathLengthByte) }
}

/// One queued item returned by `CMD_SYNC_NEXT_MESSAGE`.
public enum SyncedMessage: Sendable, Equatable {
    case contact(ContactMessage)
    case channel(ChannelMessage)
    case channelData(ChannelDataMessage)

    public init(frame: CompanionFrame) throws {
        switch frame.code {
        case CompanionResponseCode.contactMessageReceived.rawValue,
             CompanionResponseCode.contactMessageReceivedV3.rawValue:
            self = .contact(try ContactMessage(frame: frame))
        case CompanionResponseCode.channelMessageReceived.rawValue,
             CompanionResponseCode.channelMessageReceivedV3.rawValue:
            self = .channel(try ChannelMessage(frame: frame))
        case CompanionResponseCode.channelDataReceived.rawValue:
            self = .channelData(try ChannelDataMessage(frame: frame))
        default:
            throw CompanionClientError.unexpectedFrame(frame)
        }
    }
}

/// Parsed `RESP_CODE_SENT` (0x06), the reply to `CMD_SEND_TXT_MSG`:
/// code, route flag (1 = flood, 0 = direct), expected ACK (u32 LE),
/// estimated timeout (u32 LE, milliseconds).
public struct SentMessageInfo: Sendable, Equatable {
    public let isFloodRouted: Bool
    public let expectedAck: UInt32
    public let estimatedTimeoutMs: UInt32

    public init(frame: CompanionFrame) throws {
        guard frame.code == CompanionResponseCode.sent.rawValue else {
            throw CompanionClientError.unexpectedFrame(frame)
        }
        var reader = ByteReader(frame.payload)
        guard let routeFlag = reader.readUInt8(),
              let ack = reader.readUInt32LE(),
              let timeout = reader.readUInt32LE()
        else {
            throw CompanionClientError.malformedFrame("SentMessageInfo: truncated frame")
        }
        isFloodRouted = routeFlag != 0
        expectedAck = ack
        estimatedTimeoutMs = timeout
    }
}
