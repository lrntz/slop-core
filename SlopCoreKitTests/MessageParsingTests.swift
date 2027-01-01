import XCTest
@testable import SlopCoreKit

final class MessageParsingTests: XCTestCase {
    private func contactMessageFrame(
        isV3: Bool,
        pathByte: UInt8 = 0xFF,
        txtType: UInt8 = 0,
        signaturePrefix: [UInt8] = [],
        text: String,
        snrRaw: Int8 = -20
    ) -> CompanionFrame {
        var payload = Data()
        if isV3 {
            payload.append(UInt8(bitPattern: snrRaw))
            payload.append(contentsOf: [0, 0])
        }
        payload.append(Data([0xA1, 0xB2, 0xC3, 0xD4, 0xE5, 0xF6]))
        payload.append(pathByte)
        payload.append(txtType)
        payload.appendLE(UInt32(1_700_000_000))
        payload.append(Data(signaturePrefix))
        payload.append(Data(text.utf8))
        let code = isV3
            ? CompanionResponseCode.contactMessageReceivedV3.rawValue
            : CompanionResponseCode.contactMessageReceived.rawValue
        return CompanionFrame(code: code, payload: payload)
    }

    func testContactMessageLegacyDirect() throws {
        let frame = contactMessageFrame(isV3: false, text: "hello")
        let msg = try ContactMessage(frame: frame)
        XCTAssertNil(msg.snrDB)
        XCTAssertEqual(msg.route, .direct)
        XCTAssertNil(msg.route.hopCount)
        XCTAssertEqual(msg.text, "hello")
        XCTAssertEqual(msg.timestampSeconds, 1_700_000_000)
        XCTAssertEqual(msg.txtType, .plain)
        XCTAssertNil(msg.signaturePrefix)
        XCTAssertEqual([UInt8](msg.publicKeyPrefix), [0xA1, 0xB2, 0xC3, 0xD4, 0xE5, 0xF6])
    }

    func testContactMessageV3FloodWithSNR() throws {
        let frame = contactMessageFrame(isV3: true, pathByte: 3, text: "via flood", snrRaw: -20)
        let msg = try ContactMessage(frame: frame)
        XCTAssertEqual(msg.snrDB ?? 0, -5.0, accuracy: 1e-9)
        XCTAssertEqual(msg.route, .flooded(hops: 3))
        XCTAssertEqual(msg.route.hopCount, 3)
        XCTAssertEqual(msg.text, "via flood")
    }

    func testContactMessageSignedSkipsSignaturePrefix() throws {
        let frame = contactMessageFrame(
            isV3: false,
            txtType: TextMessageType.signedPlain.rawValue,
            signaturePrefix: [9, 8, 7, 6],
            text: "signed hi"
        )
        let msg = try ContactMessage(frame: frame)
        XCTAssertEqual(msg.txtType, .signedPlain)
        XCTAssertEqual([UInt8](msg.signaturePrefix ?? Data()), [9, 8, 7, 6])
        XCTAssertEqual(msg.text, "signed hi")
    }

    func testContactMessageRejectsWrongCodeAndTruncation() {
        XCTAssertThrowsError(try ContactMessage(frame: Fixtures.batteryFrame()))
        let truncated = CompanionFrame(code: 7, payload: Data([1, 2]))
        XCTAssertThrowsError(try ContactMessage(frame: truncated))
    }

    private func channelMessageFrame(
        isV3: Bool,
        channelIndex: UInt8 = 2,
        pathByte: UInt8 = 1,
        text: String,
        snrRaw: Int8 = 10
    ) -> CompanionFrame {
        var payload = Data()
        if isV3 {
            payload.append(UInt8(bitPattern: snrRaw))
            payload.append(contentsOf: [0, 0])
        }
        payload.append(channelIndex)
        payload.append(pathByte)
        payload.append(0) // txt_type plain
        payload.appendLE(UInt32(1_700_000_500))
        payload.append(Data(text.utf8))
        let code = isV3
            ? CompanionResponseCode.channelMessageReceivedV3.rawValue
            : CompanionResponseCode.channelMessageReceived.rawValue
        return CompanionFrame(code: code, payload: payload)
    }

    func testChannelMessageLegacyAndV3() throws {
        let legacy = try ChannelMessage(frame: channelMessageFrame(isV3: false, text: "chan"))
        XCTAssertEqual(legacy.channelIndex, 2)
        XCTAssertNil(legacy.snrDB)
        XCTAssertEqual(legacy.route, .flooded(hops: 1))
        XCTAssertEqual(legacy.text, "chan")

        let v3 = try ChannelMessage(frame: channelMessageFrame(isV3: true, text: "chan v3", snrRaw: 10))
        XCTAssertEqual(v3.snrDB ?? 0, 2.5, accuracy: 1e-9)
        XCTAssertEqual(v3.text, "chan v3")
    }

    func testChannelDataMessageParsing() throws {
        var payload = Data()
        payload.append(UInt8(bitPattern: Int8(-8))) // SNR -2.0 dB
        payload.append(contentsOf: [0, 0])
        payload.append(1) // channel idx
        payload.append(0xFF) // direct on receive
        payload.appendLE(UInt16(0xFFFF))
        payload.append(3)
        payload.append(Data([0xA1, 0xB2, 0xC3]))
        let frame = CompanionFrame(code: CompanionResponseCode.channelDataReceived.rawValue, payload: payload)

        let msg = try ChannelDataMessage(frame: frame)
        XCTAssertEqual(msg.snrDB, -2.0, accuracy: 1e-9)
        XCTAssertEqual(msg.channelIndex, 1)
        XCTAssertEqual(msg.route, .direct)
        XCTAssertEqual(msg.dataType, 0xFFFF)
        XCTAssertEqual([UInt8](msg.payload), [0xA1, 0xB2, 0xC3])
    }

    func testSentMessageInfoParsing() throws {
        let info = try SentMessageInfo(frame: Fixtures.sentFrame(isFlood: true))
        XCTAssertTrue(info.isFloodRouted)
        XCTAssertEqual(info.expectedAck, 0xDEADBEEF)
        XCTAssertEqual(info.estimatedTimeoutMs, 7000)
        XCTAssertThrowsError(try SentMessageInfo(frame: CompanionFrame(code: 6, payload: Data([1]))))
    }

    func testSyncedMessageDispatch() throws {
        let contact = try SyncedMessage(frame: contactMessageFrame(isV3: false, text: "x"))
        guard case .contact = contact else { return XCTFail("expected .contact") }
        XCTAssertThrowsError(try SyncedMessage(frame: Fixtures.batteryFrame()))
    }
}

final class PushEventTests: XCTestCase {
    func testAdvertAndPathUpdatedAndDeleted() throws {
        let key = Data((0 ..< 32).map { UInt8($0) })
        for code in [CompanionPushCode.advert.rawValue, CompanionPushCode.pathUpdated.rawValue] {
            let event = try CompanionPushEvent(frame: CompanionFrame(code: code, payload: key))
            switch event {
            case .advert(let k), .pathUpdated(let k):
                XCTAssertEqual(k, key)
            default:
                XCTFail("unexpected event for code \(code)")
            }
        }
        let deleted = try CompanionPushEvent(frame: CompanionFrame(
            code: CompanionPushCode.contactDeleted.rawValue, payload: key
        ))
        guard case .contactDeleted(let k) = deleted else { return XCTFail("expected contactDeleted") }
        XCTAssertEqual(k, key)
    }

    func testSendConfirmedAndMessageWaiting() throws {
        var payload = Data()
        payload.appendLE(UInt32(0x11223344))
        payload.appendLE(UInt32(1234))
        let event = try CompanionPushEvent(frame: CompanionFrame(
            code: CompanionPushCode.sendConfirmed.rawValue, payload: payload
        ))
        guard case .sendConfirmed(let ack, let roundTrip) = event else {
            return XCTFail("expected sendConfirmed")
        }
        XCTAssertEqual(ack, 0x11223344)
        XCTAssertEqual(roundTrip, 1234)

        let waiting = try CompanionPushEvent(frame: CompanionFrame(
            code: CompanionPushCode.messageWaiting.rawValue, payload: Data()
        ))
        XCTAssertEqual(waiting, .messageWaiting)
    }

    func testNewAdvertContactsFullAndOther() throws {
        let newAdvert = try CompanionPushEvent(frame: Fixtures.contactFrame(
            code: CompanionPushCode.newAdvert.rawValue, name: "Carol"
        ))
        guard case .newAdvert(let contact) = newAdvert else { return XCTFail("expected newAdvert") }
        XCTAssertEqual(contact.name, "Carol")

        let full = try CompanionPushEvent(frame: CompanionFrame(
            code: CompanionPushCode.contactsFull.rawValue, payload: Data()
        ))
        XCTAssertEqual(full, .contactsFull)

        let otherFrame = CompanionFrame(code: 0x77, payload: Data([1, 2]))
        let other = try CompanionPushEvent(frame: otherFrame)
        XCTAssertEqual(other, .other(otherFrame))
    }

    func testTruncatedKeyPushThrows() {
        let frame = CompanionFrame(code: CompanionPushCode.advert.rawValue, payload: Data([1, 2]))
        XCTAssertThrowsError(try CompanionPushEvent(frame: frame))
    }
}
