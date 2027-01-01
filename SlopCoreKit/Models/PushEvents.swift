import Foundation

/// Typed form of the asynchronous push frames the app layer acts on.
/// Parsing never traps on unknown push codes — they surface as `.other`
/// with the raw frame so callers can log the code (never the payload).
public enum CompanionPushEvent: Sendable, Equatable {
    /// `PUSH_CODE_ADVERT` (0x80): an already-known contact advertised again.
    /// Carries only the public key; re-fetch the record if details are needed.
    case advert(publicKey: Data)
    /// `PUSH_CODE_PATH_UPDATED` (0x81): the return path to a contact changed.
    case pathUpdated(publicKey: Data)
    /// `PUSH_CODE_SEND_CONFIRMED` (0x82): ack + round-trip time (ms) for a
    /// direct message previously handed to the radio via `CMD_SEND_TXT_MSG`.
    case sendConfirmed(ack: UInt32, roundTripMs: UInt32)
    /// `PUSH_CODE_MSG_WAITING` (0x83): drain with `CMD_SYNC_NEXT_MESSAGE`.
    case messageWaiting
    /// `PUSH_CODE_NEW_ADVERT` (0x8A): a full contact record for a newly
    /// discovered contact (manual-add mode).
    case newAdvert(Contact)
    /// `PUSH_CODE_CONTACT_DELETED` (0x8F): a contact was removed/overwritten.
    case contactDeleted(publicKey: Data)
    /// `PUSH_CODE_CONTACTS_FULL` (0x90): contact table is full.
    case contactsFull
    /// Any other push code, passed through uninterpreted.
    case other(CompanionFrame)

    public init(frame: CompanionFrame) throws {
        guard let pushCode = CompanionPushCode(rawValue: frame.code) else {
            self = .other(frame)
            return
        }
        switch pushCode {
        case .advert:
            self = .advert(publicKey: try Self.publicKey(in: frame))
        case .pathUpdated:
            self = .pathUpdated(publicKey: try Self.publicKey(in: frame))
        case .sendConfirmed:
            var reader = ByteReader(frame.payload)
            guard let ack = reader.readUInt32LE(),
                  let roundTrip = reader.readUInt32LE()
            else {
                throw CompanionClientError.malformedFrame("SendConfirmed: truncated frame")
            }
            self = .sendConfirmed(ack: ack, roundTripMs: roundTrip)
        case .messageWaiting:
            self = .messageWaiting
        case .newAdvert:
            self = .newAdvert(try Contact(frame: frame))
        case .contactDeleted:
            self = .contactDeleted(publicKey: try Self.publicKey(in: frame))
        case .contactsFull:
            self = .contactsFull
        default:
            self = .other(frame)
        }
    }

    private static func publicKey(in frame: CompanionFrame) throws -> Data {
        var reader = ByteReader(frame.payload)
        guard let key = reader.readBytes(32) else {
            throw CompanionClientError.malformedFrame("Push 0x\(String(frame.code, radix: 16)): missing public key")
        }
        return key
    }
}
