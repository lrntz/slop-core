import XCTest
@testable import SlopCoreKit

final class ChannelParsingTests: XCTestCase {
    func testChannelInfoParsingPublicChannel() throws {
        let frame = Fixtures.channelInfoFrame(index: 0, name: "Public", secret: ChannelSecret.publicChannel)
        let info = try ChannelInfo(frame: frame)
        XCTAssertEqual(info.index, 0)
        XCTAssertEqual(info.name, "Public")
        XCTAssertTrue(info.hasNonZeroSecret)
        XCTAssertTrue(info.isPublicChannel)
        XCTAssertFalse(info.isEmpty)
    }

    func testChannelInfoEmptySlot() throws {
        let frame = Fixtures.channelInfoFrame(index: 3, name: "", secret: Data(repeating: 0, count: 16))
        let info = try ChannelInfo(frame: frame)
        XCTAssertTrue(info.isEmpty)
        XCTAssertFalse(info.hasNonZeroSecret)
        XCTAssertFalse(info.isPublicChannel)
    }

    func testChannelInfoRejectsTruncated() {
        let frame = CompanionFrame(code: CompanionResponseCode.channelInfo.rawValue, payload: Data([1, 2]))
        XCTAssertThrowsError(try ChannelInfo(frame: frame))
        XCTAssertThrowsError(try ChannelInfo(frame: Fixtures.batteryFrame()))
    }
}

final class ChannelBuilderTests: XCTestCase {
    func testSetChannelLayout() {
        let secret = Data((0 ..< 16).map { UInt8($0) })
        let data = CompanionCommand.setChannel(index: 1, name: "Test", secret: secret)
        XCTAssertEqual(data.count, 50)
        XCTAssertEqual(data[0], CompanionCommandCode.setChannel.rawValue)
        XCTAssertEqual(data[1], 1)
        XCTAssertEqual([UInt8](data[34 ..< 50]), [UInt8](secret))
        let nameField = data[2 ..< 34]
        XCTAssertEqual(String(decoding: nameField.prefix(4), as: UTF8.self), "Test")
        XCTAssertTrue(nameField.dropFirst(4).allSatisfy { $0 == 0 })
    }

    func testHashtagSecretKnownVector() throws {
        // SHA256("#test") first 16 bytes, per the protocol documentation.
        let secret = try ChannelSecret.hashtag(named: "#test")
        let hex = secret.map { String(format: "%02X", $0) }.joined().lowercased()
        XCTAssertEqual(hex, "9cd8fcf22a47333b591d96a2b848b73f")
    }

    func testHashtagSecretRequiresHashtagPrefix() {
        XCTAssertThrowsError(try ChannelSecret.hashtag(named: "test"))
        XCTAssertThrowsError(try ChannelSecret.hashtag(named: "#"))
    }

    func testRandomSecretShape() throws {
        for _ in 0 ..< 20 {
            let secret = try ChannelSecret.random()
            XCTAssertEqual(secret.count, 16)
            XCTAssertFalse(ChannelSecret.isAllZero(secret))
        }
    }

    func testPublicChannelSecretBytes() {
        let hex = ChannelSecret.publicChannel.map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "8b3387e9c5cdea6ac9e5edbaa115cd72")
    }
}
