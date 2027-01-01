import XCTest
@testable import SlopCoreKit

final class BuilderLayoutTests: XCTestCase {
    func testSendTextMessageLayout() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let prefix = Data([0xA1, 0xB2, 0xC3, 0xD4, 0xE5, 0xF6])
        let data = CompanionCommand.sendTextMessage(
            publicKeyPrefix: prefix, text: "hello", timestamp: date
        )
        XCTAssertEqual(data.count, 13 + 5)
        XCTAssertEqual(data[0], CompanionCommandCode.sendTextMessage.rawValue)
        XCTAssertEqual(data[1], 0) // txt_type plain
        XCTAssertEqual(data[2], 0) // attempt
        var ts = Data()
        ts.appendLE(UInt32(1_700_000_000))
        XCTAssertEqual(data[3 ..< 7], ts)
        XCTAssertEqual(data[7 ..< 13], prefix)
        XCTAssertEqual(String(decoding: data[13...], as: UTF8.self), "hello")
    }

    func testSendTextMessageToPublicKeyUsesPrefix() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let key = Data((0 ..< 32).map { UInt8($0) })
        let data = CompanionCommand.sendTextMessage(toPublicKey: key, text: "hi", timestamp: date)
        XCTAssertEqual([UInt8](data[7 ..< 13]), [0, 1, 2, 3, 4, 5])
    }

    func testSimpleCommandLayouts() {
        XCTAssertEqual([UInt8](CompanionCommand.sendSelfAdvert(flood: true)), [7, 1])
        XCTAssertEqual([UInt8](CompanionCommand.sendSelfAdvert(flood: false)), [7, 0])
        XCTAssertEqual([UInt8](CompanionCommand.getTuningParams()), [43])
        XCTAssertEqual([UInt8](CompanionCommand.setPathHashMode(2)), [61, 0, 2])
        XCTAssertEqual([UInt8](CompanionCommand.setRadioTXPower(-5)), [12, UInt8(bitPattern: Int8(-5))])

        var latLon = Data([14])
        latLon.appendLE(Int32(48_200_000))
        latLon.appendLE(Int32(-120_000))
        XCTAssertEqual(
            CompanionCommand.setAdvertLatLon(latitude: 48.2, longitude: -0.12),
            latLon
        )
    }

    func testSetRadioParamsLayoutWithAndWithoutRepeat() {
        let plain = CompanionCommand.setRadioParams(
            frequencyMHz: 910.525, bandwidthKHz: 62.5, spreadingFactor: 7, codingRate: 5
        )
        XCTAssertEqual(plain.count, 11)
        XCTAssertEqual(plain[0], 11)
        var freq = Data(); freq.appendLE(UInt32(910_525))
        var bw = Data(); bw.appendLE(UInt32(62_500))
        XCTAssertEqual(plain[1 ..< 5], freq)
        XCTAssertEqual(plain[5 ..< 9], bw)
        XCTAssertEqual(plain[9], 7)
        XCTAssertEqual(plain[10], 5)

        let withRepeat = CompanionCommand.setRadioParams(
            frequencyMHz: 910.525, bandwidthKHz: 62.5, spreadingFactor: 7, codingRate: 5,
            clientRepeat: true
        )
        XCTAssertEqual(withRepeat.count, 12)
        XCTAssertEqual(withRepeat[11], 1)
        XCTAssertEqual(withRepeat.prefix(11), plain)
    }

    func testSetOtherParamsChainEncoding() {
        XCTAssertEqual(
            [UInt8](CompanionCommand.setOtherParams(manualAddContacts: 1)),
            [38, 1]
        )
        XCTAssertEqual(
            [UInt8](CompanionCommand.setOtherParams(manualAddContacts: 1, telemetryMode: 0x15)),
            [38, 1, 0x15]
        )
        // multiACKs present without location policy -> location byte sent as 0.
        XCTAssertEqual(
            [UInt8](CompanionCommand.setOtherParams(manualAddContacts: 0, telemetryMode: 0x15, multiACKs: 2)),
            [38, 0, 0x15, 0, 2]
        )
        XCTAssertEqual(
            [UInt8](CompanionCommand.setOtherParams(
                manualAddContacts: 1, telemetryMode: 0x15, advertLocationPolicy: 2, multiACKs: 1
            )),
            [38, 1, 0x15, 2, 1]
        )
    }

    func testTelemetryBitfieldPacking() {
        XCTAssertEqual(
            CompanionCommand.telemetryModeBitfield(base: 1, location: 2, environment: 3),
            0b11_10_01
        )
        // Modes wider than 2 bits are masked, matching the firmware's decode.
        XCTAssertEqual(
            CompanionCommand.telemetryModeBitfield(base: 0xFF, location: 0, environment: 0),
            0x03
        )
    }

    func testKeyCommandsLayout() {
        let key = Data((0 ..< 32).map { UInt8($0) })
        XCTAssertEqual(CompanionCommand.removeContact(publicKey: key).first, 15)
        XCTAssertEqual(CompanionCommand.removeContact(publicKey: key).count, 33)
        XCTAssertEqual(CompanionCommand.resetPath(publicKey: key).first, 13)
        XCTAssertEqual(CompanionCommand.getContactByKey(key).first, 30)
        XCTAssertEqual(CompanionCommand.getContactByKey(key).dropFirst(), key)
    }

    func testTuningParamsLayout() {
        let data = CompanionCommand.setTuningParams(
            TuningParams(rxDelayBaseMillis: 100, airtimeFactorMillis: 250)
        )
        var expected = Data([21])
        expected.appendLE(UInt32(100))
        expected.appendLE(UInt32(250))
        XCTAssertEqual(data, expected)
    }
}
