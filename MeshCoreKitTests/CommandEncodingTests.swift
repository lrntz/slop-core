import XCTest
@testable import MeshCoreKit

final class CommandEncodingTests: XCTestCase {
    func testAppStartLayout() {
        let data = CompanionCommand.appStart(appName: "MeshCoreMac")
        XCTAssertEqual(data.count, 8 + "MeshCoreMac".count)
        XCTAssertEqual(data[0], CompanionCommandCode.appStart.rawValue)
        XCTAssertEqual([UInt8](data[1 ..< 8]), [0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(String(decoding: data[8...], as: UTF8.self), "MeshCoreMac")
    }

    func testDeviceQuery() {
        XCTAssertEqual([UInt8](CompanionCommand.deviceQuery()), [22, 3])
    }

    func testSetDeviceTimeLittleEndian() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let data = CompanionCommand.setDeviceTime(date)
        XCTAssertEqual(data[0], 6)
        let seconds = UInt32(data[1]) | UInt32(data[2]) << 8 | UInt32(data[3]) << 16 | UInt32(data[4]) << 24
        XCTAssertEqual(seconds, 1_700_000_000)
    }

    func testGetContactsWithAndWithoutSince() {
        XCTAssertEqual([UInt8](CompanionCommand.getContacts()), [4])
        var expected = Data([4])
        expected.appendLE(UInt32(42))
        XCTAssertEqual(CompanionCommand.getContacts(since: 42), expected)
    }

    func testSendChannelTextLayout() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let data = CompanionCommand.sendChannelText(channelIndex: 2, text: "hello", timestamp: date)
        XCTAssertEqual(data[0], 3)
        XCTAssertEqual(data[1], 0) // txt_type plain
        XCTAssertEqual(data[2], 2)
        XCTAssertEqual(String(decoding: data[7...], as: UTF8.self), "hello")
    }

    func testFrameRoundTrip() {
        let frame = CompanionFrame(code: 0x83, payload: Data())
        let decoded = CompanionFrame(data: frame.data)
        XCTAssertEqual(decoded, frame)
        XCTAssertTrue(frame.isPush)
        XCTAssertNil(CompanionFrame(data: Data()))
    }
}
