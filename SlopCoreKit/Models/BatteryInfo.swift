import Foundation

/// Parsed `PACKET_BATTERY` (0x0C), the reply to `CMD_GET_BATT_AND_STORAGE`.
/// Layout: code, battery millivolts (u16 LE), used storage KB (u32 LE),
/// total storage KB (u32 LE).
public struct BatteryInfo: Sendable, Equatable {
    public let batteryMillivolts: UInt16
    public let usedStorageKB: UInt32
    public let totalStorageKB: UInt32

    public var batteryVolts: Double { Double(batteryMillivolts) / 1_000 }

    public init(frame: CompanionFrame) throws {
        guard frame.code == CompanionResponseCode.batteryAndStorage.rawValue else {
            throw CompanionClientError.unexpectedFrame(frame)
        }
        var reader = ByteReader(frame.payload)
        guard let mv = reader.readUInt16LE(),
              let used = reader.readUInt32LE(),
              let total = reader.readUInt32LE()
        else {
            throw CompanionClientError.malformedFrame("BatteryInfo: truncated frame")
        }
        batteryMillivolts = mv
        usedStorageKB = used
        totalStorageKB = total
    }
}
