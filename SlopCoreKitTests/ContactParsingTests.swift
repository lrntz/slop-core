import XCTest
@testable import SlopCoreKit

final class ContactParsingTests: XCTestCase {
    func testContactParsingFullRecord() throws {
        // Path byte 2 = 2 hops × 1-byte hashes; flags bit0 = favorite.
        let frame = Fixtures.contactFrame(
            advertType: 1,
            flags: 0x01,
            outPathLengthByte: 2,
            name: "Alice"
        )
        let contact = try Contact(frame: frame)

        XCTAssertEqual(contact.publicKey.count, 32)
        XCTAssertEqual(contact.publicKey.first, 0)
        XCTAssertEqual(contact.publicKey.last, 31)
        XCTAssertEqual(contact.advertType, .chat)
        XCTAssertTrue(contact.isFavorite)
        XCTAssertEqual(contact.name, "Alice")
        XCTAssertEqual(contact.lastAdvertTimestamp, 1_700_000_000)
        XCTAssertEqual(contact.lastAdvertDate, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(contact.latitude, 48.2, accuracy: 1e-9)
        XCTAssertEqual(contact.longitude, -0.12, accuracy: 1e-9)
        XCTAssertTrue(contact.hasLocation)
        XCTAssertEqual(contact.lastModified, 1_700_000_100)
        XCTAssertTrue(contact.hasKnownPath)
        XCTAssertEqual(contact.hopCount, 2)
        XCTAssertEqual([UInt8](contact.outPath), [0xAA, 0xAB])
        XCTAssertEqual(contact.publicKeyPrefix.count, 6)
    }

    func testContactUnknownPath() throws {
        let contact = try Contact(frame: Fixtures.contactFrame(outPathLengthByte: 0xFF))
        XCTAssertFalse(contact.hasKnownPath)
        XCTAssertNil(contact.hopCount)
        XCTAssertTrue(contact.outPath.isEmpty)
    }

    func testContactZeroHopKnownPath() throws {
        let contact = try Contact(frame: Fixtures.contactFrame(outPathLengthByte: 0))
        XCTAssertTrue(contact.hasKnownPath)
        XCTAssertEqual(contact.hopCount, 0)
        XCTAssertTrue(contact.outPath.isEmpty)
    }

    func testContactTwoByteHashPathDecoding() throws {
        // hashCount=3, hashSize=2 -> byte (1 << 6) | 3, six path bytes on wire.
        let contact = try Contact(frame: Fixtures.contactFrame(outPathLengthByte: 0x43))
        XCTAssertEqual(contact.hopCount, 3)
        XCTAssertEqual(contact.outPath.count, 6)
        XCTAssertEqual([UInt8](contact.outPath), [0xAA, 0xAB, 0xAC, 0xAD, 0xAE, 0xAF])
    }

    func testContactAdvertTypes() throws {
        for (raw, type) in [(UInt8(2), AdvertType.repeater), (3, .roomServer), (4, .sensor), (0, .none)] {
            let contact = try Contact(frame: Fixtures.contactFrame(advertType: raw))
            XCTAssertEqual(contact.advertType, type)
        }
        let future = try Contact(frame: Fixtures.contactFrame(advertType: 9))
        XCTAssertNil(future.advertType)
        XCTAssertEqual(future.advertTypeRaw, 9)
    }

    func testContactRejectsWrongCodeAndTruncation() {
        XCTAssertThrowsError(try Contact(frame: Fixtures.batteryFrame()))
        let truncated = CompanionFrame(code: 3, payload: Data([1, 2, 3]))
        XCTAssertThrowsError(try Contact(frame: truncated))
    }

    func testNewAdvertPushParsesAsContact() throws {
        let frame = Fixtures.contactFrame(code: CompanionPushCode.newAdvert.rawValue, name: "Bob")
        let contact = try Contact(frame: frame)
        XCTAssertEqual(contact.name, "Bob")
    }
}
