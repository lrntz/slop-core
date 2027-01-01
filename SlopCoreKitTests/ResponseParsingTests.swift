import XCTest
@testable import SlopCoreKit

/// Fixture builders shared by parsing tests.
enum Fixtures {
    static func padded(_ string: String, _ width: Int) -> Data {
        var bytes = [UInt8](string.data(using: .utf8) ?? Data())
        while bytes.count < width { bytes.append(0) }
        return Data(bytes.prefix(width))
    }

    static func deviceInfoFrame() -> CompanionFrame {
        var payload = Data()
        payload.append(12) // firmware version code
        payload.append(100) // maxContacts / 2  -> 200
        payload.append(8) // maxChannels
        payload.appendLE(UInt32(123456)) // BLE PIN field — parser must skip it
        payload.append(padded("19 Feb 2025", 12))
        payload.append(padded("Wio Tracker L1 Pro", 40))
        payload.append(padded("1.12.0", 20))
        payload.append(1) // client-repeat enabled (v9+)
        payload.append(1) // path hash mode (v10+)
        return CompanionFrame(code: CompanionResponseCode.deviceInfo.rawValue, payload: payload)
    }

    static func selfInfoFrame() -> CompanionFrame {
        var payload = Data()
        payload.append(1) // advert type: chat
        payload.append(UInt8(bitPattern: Int8(17))) // TX power 17 dBm
        payload.append(22) // max TX power
        payload.append(Data((0 ..< 32).map { UInt8($0) })) // public key 00…1F
        payload.appendLE(Int32(48_200_000)) // lat 48.2
        payload.appendLE(Int32(-120_000)) // lon -0.12
        payload.append(1) // multi-ACKs
        payload.append(0) // location policy
        payload.append(0b0001_0101) // telemetry mode bitfield
        payload.append(0) // manual add contacts
        payload.appendLE(UInt32(910_525)) // 910.525 MHz
        payload.appendLE(UInt32(62_500)) // 62.5 kHz
        payload.append(7) // SF
        payload.append(5) // CR
        payload.append("Test Node".data(using: .utf8)!)
        return CompanionFrame(code: CompanionResponseCode.selfInfo.rawValue, payload: payload)
    }

    /// Contact record frame (RESP_CODE_CONTACT by default) with seeds the
    /// tests can vary. `publicKeySeed` fills key bytes with seed, seed+1, …
    static func contactFrame(
        code: UInt8 = CompanionResponseCode.contact.rawValue,
        publicKeySeed: UInt8 = 0,
        advertType: UInt8 = 1,
        flags: UInt8 = 0,
        outPathLengthByte: UInt8 = 0xFF,
        outPathSeed: UInt8 = 0xAA,
        name: String = "Alice",
        lastAdvert: UInt32 = 1_700_000_000,
        latitudeE6: Int32 = 48_200_000,
        longitudeE6: Int32 = -120_000,
        lastModified: UInt32 = 1_700_000_100
    ) -> CompanionFrame {
        var payload = Data()
        payload.append(Data((0 ..< 32).map { publicKeySeed &+ UInt8($0) }))
        payload.append(advertType)
        payload.append(flags)
        payload.append(outPathLengthByte)
        payload.append(Data((0 ..< 64).map { outPathSeed &+ UInt8($0) }))
        payload.append(padded(name, 32))
        payload.appendLE(lastAdvert)
        payload.appendLE(latitudeE6)
        payload.appendLE(longitudeE6)
        payload.appendLE(lastModified)
        return CompanionFrame(code: code, payload: payload)
    }

    static func channelInfoFrame(index: UInt8, name: String, secret: Data) -> CompanionFrame {
        var payload = Data([index])
        payload.append(padded(name, 32))
        payload.append(secret)
        return CompanionFrame(code: CompanionResponseCode.channelInfo.rawValue, payload: payload)
    }

    static func sentFrame(isFlood: Bool = true, ack: UInt32 = 0xDEADBEEF, timeoutMs: UInt32 = 7000) -> CompanionFrame {
        var payload = Data([isFlood ? 1 : 0])
        payload.appendLE(ack)
        payload.appendLE(timeoutMs)
        return CompanionFrame(code: CompanionResponseCode.sent.rawValue, payload: payload)
    }

    static func batteryFrame() -> CompanionFrame {
        var payload = Data()
        payload.appendLE(UInt16(3900))
        payload.appendLE(UInt32(1024))
        payload.appendLE(UInt32(8192))
        return CompanionFrame(code: CompanionResponseCode.batteryAndStorage.rawValue, payload: payload)
    }
}

final class ResponseParsingTests: XCTestCase {
    func testDeviceInfoParsing() throws {
        let info = try DeviceInfo(frame: Fixtures.deviceInfoFrame())
        XCTAssertEqual(info.firmwareVersionCode, 12)
        XCTAssertEqual(info.maxContacts, 200)
        XCTAssertEqual(info.maxChannels, 8)
        XCTAssertEqual(info.firmwareBuildDate, "19 Feb 2025")
        XCTAssertEqual(info.manufacturerModel, "Wio Tracker L1 Pro")
        XCTAssertEqual(info.firmwareVersion, "1.12.0")
        XCTAssertEqual(info.clientRepeatEnabled, true)
        XCTAssertEqual(info.pathHashMode, 1)
    }

    func testDeviceInfoRejectsWrongCode() {
        XCTAssertThrowsError(try DeviceInfo(frame: Fixtures.batteryFrame()))
    }

    func testDeviceInfoRejectsTruncatedPayload() {
        let frame = CompanionFrame(code: 13, payload: Data([3, 10]))
        XCTAssertThrowsError(try DeviceInfo(frame: frame))
    }

    func testSelfInfoParsing() throws {
        let info = try SelfInfo(frame: Fixtures.selfInfoFrame())
        XCTAssertEqual(info.advertType, 1)
        XCTAssertTrue(info.isChatNode)
        XCTAssertEqual(info.txPowerDBm, 17)
        XCTAssertEqual(info.maxTXPowerDBm, 22)
        XCTAssertEqual(info.publicKey.count, 32)
        XCTAssertEqual(info.publicKeyHex, (0 ..< 32).map { String(format: "%02X", $0) }.joined())
        XCTAssertEqual(info.latitude, 48.2, accuracy: 1e-9)
        XCTAssertEqual(info.longitude, -0.12, accuracy: 1e-9)
        XCTAssertEqual(info.radioFrequencyMHz, 910.525, accuracy: 1e-9)
        XCTAssertEqual(info.radioBandwidthKHz, 62.5, accuracy: 1e-9)
        XCTAssertEqual(info.spreadingFactor, 7)
        XCTAssertEqual(info.codingRate, 5)
        XCTAssertEqual(info.nodeName, "Test Node")
    }

    func testBatteryParsing() throws {
        let info = try BatteryInfo(frame: Fixtures.batteryFrame())
        XCTAssertEqual(info.batteryMillivolts, 3900)
        XCTAssertEqual(info.batteryVolts, 3.9, accuracy: 1e-9)
        XCTAssertEqual(info.usedStorageKB, 1024)
        XCTAssertEqual(info.totalStorageKB, 8192)
    }
}
