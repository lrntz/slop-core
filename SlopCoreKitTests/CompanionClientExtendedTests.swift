import XCTest
@testable import SlopCoreKit

final class CompanionClientExtendedTests: XCTestCase {
    private func makeClient(responder: @escaping @Sendable (Data) -> [Data]) -> (CompanionClient, FakeTransport) {
        let transport = FakeTransport()
        transport.responder = responder
        return (CompanionClient(transport: transport), transport)
    }

    private func contactsStartFrame(total: UInt32) -> Data {
        var payload = Data()
        payload.appendLE(total)
        return CompanionFrame(code: CompanionResponseCode.contactsStart.rawValue, payload: payload).data
    }

    private func contactsEndFrame(mostRecent: UInt32) -> Data {
        var payload = Data()
        payload.appendLE(mostRecent)
        return CompanionFrame(code: CompanionResponseCode.endOfContacts.rawValue, payload: payload).data
    }

    func testGetContactsEnumeration() async throws {
        // Total count on the radio is 7; only 2 contacts follow (since filter
        // in a real sync — here just verifying collection until END).
        let frames = [
            contactsStartFrame(total: 7),
            Fixtures.contactFrame(name: "Alice", lastModified: 111).data,
            Fixtures.contactFrame(publicKeySeed: 40, name: "Bob", lastModified: 222).data,
            contactsEndFrame(mostRecent: 222),
        ]
        let (client, transport) = makeClient { _ in frames }

        let result = try await client.getContacts(timeout: .seconds(5))
        XCTAssertEqual(result.totalCount, 7)
        XCTAssertEqual(result.mostRecentLastModified, 222)
        XCTAssertEqual(result.contacts.map(\.name), ["Alice", "Bob"])
        XCTAssertEqual(transport.written.first?.first, CompanionCommandCode.getContacts.rawValue)
    }

    func testGetContactsWritesSinceCursor() async throws {
        let frames = [contactsStartFrame(total: 0), contactsEndFrame(mostRecent: 0)]
        let (client, transport) = makeClient { _ in frames }
        _ = try await client.getContacts(since: 42, timeout: .seconds(5))
        var expected = Data([CompanionCommandCode.getContacts.rawValue])
        expected.appendLE(UInt32(42))
        XCTAssertEqual(transport.written.first, expected)
    }

    func testGetContactsTimeout() async {
        let (client, _) = makeClient { _ in [] }
        do {
            _ = try await client.getContacts(timeout: .milliseconds(100))
            XCTFail("expected timeout")
        } catch CompanionClientError.timeout(let code) {
            XCTAssertEqual(code, CompanionCommandCode.getContacts.rawValue)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testGetContactsDeviceError() async {
        let (client, _) = makeClient { _ in [Data([1, 4])] } // ERR BAD_STATE (iterator busy)
        do {
            _ = try await client.getContacts(timeout: .seconds(5))
            XCTFail("expected deviceError")
        } catch CompanionClientError.deviceError(let code, let raw) {
            XCTAssertEqual(code, .badState)
            XCTAssertEqual(raw, 4)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testFetchChannelsSequence() async throws {
        let secrets = (0 ..< 3).map { _ in Data((0 ..< 16).map { UInt8($0) }) }
        let (client, transport) = makeClient { data in
            let idx = Int(data[1])
            return [Fixtures.channelInfoFrame(
                index: UInt8(idx), name: "Ch\(idx)", secret: secrets[idx]
            ).data]
        }
        let channels = try await client.fetchChannels(maxChannels: 3)
        XCTAssertEqual(channels.map(\.name), ["Ch0", "Ch1", "Ch2"])
        XCTAssertEqual(transport.written.map { [$0[0], $0[1]] }, [[31, 0], [31, 1], [31, 2]])
    }

    func testSetChannelRefusesNamedAllZeroSecret() async {
        let (client, transport) = makeClient { _ in [Data([0])] }
        do {
            try await client.setChannel(index: 1, name: "Secret?", secret: Data(repeating: 0, count: 16))
            XCTFail("expected illegalArgument")
        } catch CompanionClientError.illegalArgument {
            XCTAssertTrue(transport.written.isEmpty)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testSetChannelDeleteAndCreate() async throws {
        let (client, transport) = makeClient { _ in [Data([0])] }
        try await client.setChannel(index: 2, name: "", secret: Data(repeating: 0, count: 16))
        let secret = Data((0 ..< 16).map { UInt8($0) })
        try await client.setChannel(index: 2, name: "New", secret: secret)
        XCTAssertEqual(transport.written.count, 2)
        XCTAssertTrue(transport.written.allSatisfy { $0.count == 50 })
    }

    func testSyncNextMessageVariants() async throws {
        // No more messages.
        let (client1, _) = makeClient { _ in
            [CompanionFrame(code: CompanionResponseCode.noMoreMessages.rawValue, payload: Data()).data]
        }
        let none = try await client1.syncNextMessage()
        XCTAssertNil(none)

        // Channel message V3.
        var payload = Data()
        payload.append(UInt8(bitPattern: Int8(12))) // SNR 3.0
        payload.append(contentsOf: [0, 0, 1, 0xFF, 0])
        payload.appendLE(UInt32(1_700_000_000))
        payload.append(Data("chan".utf8))
        let (client2, _) = makeClient { _ in
            [CompanionFrame(code: CompanionResponseCode.channelMessageReceivedV3.rawValue, payload: payload).data]
        }
        let synced = try await client2.syncNextMessage()
        guard case .channel(let msg) = try XCTUnwrap(synced) else {
            return XCTFail("expected channel message")
        }
        XCTAssertEqual(msg.text, "chan")
        XCTAssertEqual(msg.snrDB ?? 0, 3.0, accuracy: 1e-9)
    }

    func testDrainMessagesUntilEmpty() async throws {
        let transport = FakeTransport()
        let client = CompanionClient(transport: transport)
        // Serialized by the client actor's single-in-flight rule; the
        // responder is only invoked from write(), one call at a time, and
        // the transport records each write before invoking it.
        transport.responder = { _ in
            switch transport.written.count {
            case 1:
                var payload = Data([1, 2, 3, 4, 5, 6, 0xFF, 0])
                payload.appendLE(UInt32(1_700_000_000))
                payload.append(Data("first".utf8))
                return [CompanionFrame(code: 7, payload: payload).data]
            case 2:
                var payload = Data([0, 0xFF, 0])
                payload.appendLE(UInt32(1_700_000_100))
                payload.append(Data("second".utf8))
                return [CompanionFrame(code: 8, payload: payload).data]
            default:
                return [CompanionFrame(code: CompanionResponseCode.noMoreMessages.rawValue, payload: Data()).data]
            }
        }

        let drained = try await client.drainMessages()
        XCTAssertEqual(drained.count, 2)
        guard case .contact(let first) = drained[0], case .channel(let second) = drained[1] else {
            return XCTFail("expected contact then channel")
        }
        XCTAssertEqual(first.text, "first")
        XCTAssertEqual(second.text, "second")
    }

    func testSendTextMessageParsesSentAndWritesPrefix() async throws {
        let key = Data((0 ..< 32).map { UInt8($0) })
        let (client, transport) = makeClient { _ in [Fixtures.sentFrame(isFlood: false).data] }

        let sent = try await client.sendTextMessage(toPublicKey: key, text: "hello")
        XCTAssertFalse(sent.isFloodRouted)
        XCTAssertEqual(sent.expectedAck, 0xDEADBEEF)
        XCTAssertEqual(sent.estimatedTimeoutMs, 7000)

        let written = try XCTUnwrap(transport.written.first)
        XCTAssertEqual(written.first, CompanionCommandCode.sendTextMessage.rawValue)
        XCTAssertEqual([UInt8](written[7 ..< 13]), [0, 1, 2, 3, 4, 5])
    }

    func testSendTextMessageValidation() async {
        let key = Data(repeating: 1, count: 32)
        let (client, transport) = makeClient { _ in [Fixtures.sentFrame().data] }

        do {
            _ = try await client.sendTextMessage(toPublicKey: key, text: String(repeating: "a", count: 161))
            XCTFail("expected illegalArgument for over-long text")
        } catch CompanionClientError.illegalArgument {
            XCTAssertTrue(transport.written.isEmpty)
        } catch {
            XCTFail("unexpected error: \(error)")
        }

        do {
            _ = try await client.sendChannelText(channelIndex: 0, text: "")
            XCTFail("expected illegalArgument for empty text")
        } catch CompanionClientError.illegalArgument {
            XCTAssertTrue(transport.written.isEmpty)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testGetContactByKey() async throws {
        let (client, transport) = makeClient { _ in
            [Fixtures.contactFrame(name: "Zed").data]
        }
        let key = try Contact(frame: Fixtures.contactFrame(name: "Zed")).publicKey
        let contact = try await client.getContactByKey(key)
        XCTAssertEqual(contact.name, "Zed")
        XCTAssertEqual(transport.written.first?.first, CompanionCommandCode.getContactByKey.rawValue)
    }

    func testRadioSettingsValidation() async {
        let (client, transport) = makeClient { _ in [Data([0])] }

        do {
            try await client.setRadioParams(frequencyMHz: 100, bandwidthKHz: 62.5, spreadingFactor: 7, codingRate: 5)
            XCTFail("expected illegalArgument")
        } catch CompanionClientError.illegalArgument {
        } catch {
            XCTFail("unexpected error: \(error)")
        }

        do {
            try await client.setPathHashMode(3)
            XCTFail("expected illegalArgument")
        } catch CompanionClientError.illegalArgument {
        } catch {
            XCTFail("unexpected error: \(error)")
        }

        do {
            try await client.setAdvertLatLon(latitude: 91, longitude: 0)
            XCTFail("expected illegalArgument")
        } catch CompanionClientError.illegalArgument {
        } catch {
            XCTFail("unexpected error: \(error)")
        }

        XCTAssertTrue(transport.written.isEmpty)
    }

    func testTuningParamsRoundTrip() async throws {
        var payload = Data()
        payload.appendLE(UInt32(125))
        payload.appendLE(UInt32(250))
        let frame = CompanionFrame(code: CompanionResponseCode.tuningParams.rawValue, payload: payload)
        let (client, _) = makeClient { _ in [frame.data] }
        let params = try await client.getTuningParams()
        XCTAssertEqual(params.rxDelayBaseMillis, 125)
        XCTAssertEqual(params.airtimeFactorMillis, 250)
    }
}
