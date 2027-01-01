import Foundation

/// Parsed `RESP_CODE_TUNING_PARAMS` (0x17): values are sent on the wire as
/// milliseconds (the firmware stores seconds as floats and scales by 1000).
///
/// `rxDelayBase` is the base receive delay; `airtimeFactor` scales the
/// estimated airtime used for retransmit/timeout calculations.
public struct TuningParams: Sendable, Equatable {
    public let rxDelayBaseMillis: UInt32
    public let airtimeFactorMillis: UInt32

    public init(rxDelayBaseMillis: UInt32, airtimeFactorMillis: UInt32) {
        self.rxDelayBaseMillis = rxDelayBaseMillis
        self.airtimeFactorMillis = airtimeFactorMillis
    }

    public init(frame: CompanionFrame) throws {
        guard frame.code == CompanionResponseCode.tuningParams.rawValue else {
            throw CompanionClientError.unexpectedFrame(frame)
        }
        var reader = ByteReader(frame.payload)
        guard let rx = reader.readUInt32LE(),
              let airtime = reader.readUInt32LE()
        else {
            throw CompanionClientError.malformedFrame("TuningParams: truncated frame")
        }
        rxDelayBaseMillis = rx
        airtimeFactorMillis = airtime
    }
}

/// Parsed `RESP_CODE_CONTACTS_START`…`END_OF_CONTACTS` enumeration result:
/// the contacts collected between the two markers, plus the metadata frames.
///
/// Note the START frame's count is the radio's *total* contact count, not
/// the filtered count — with a `since` cursor only newer contacts follow.
public struct ContactsSyncResult: Sendable, Equatable {
    public let contacts: [Contact]
    public let totalCount: UInt32
    /// Most recent `lastModified` among returned contacts (0 when none new).
    /// Pass this back as the `since` cursor on the next sync.
    public let mostRecentLastModified: UInt32

    public init(contacts: [Contact], totalCount: UInt32, mostRecentLastModified: UInt32) {
        self.contacts = contacts
        self.totalCount = totalCount
        self.mostRecentLastModified = mostRecentLastModified
    }
}
