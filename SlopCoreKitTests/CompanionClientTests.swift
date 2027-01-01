import XCTest
@testable import SlopCoreKit

final class FakeTransport: MeshTransport, @unchecked Sendable {
    var onPairingRequired: (@Sendable () -> Void)?
    var onDisconnected: (@Sendable () -> Void)?

    private let (stream, continuation) = AsyncStream<Data>.makeStream()
    var frames: AsyncStream<Data> { stream }

    var responder: (@Sendable (Data) -> [Data])?
    private let lock = NSLock()
    private(set) var written: [Data] = []

    func startScan() async throws -> AsyncStream<[DiscoveredDevice]> {
        AsyncStream { $0.finish() }
    }
    func stopScan() {}
    func connect(to device: DiscoveredDevice) async throws {}
    func connectToKnownPeripheral(id: UUID) async throws {}
    func disconnect() {}

    func write(_ data: Data) async throws {
        lock.lock()
        written.append(data)
        lock.unlock()
        for frame in responder?(data) ?? [] {
            continuation.yield(frame)
        }
    }

    func emit(_ data: Data) {
        continuation.yield(data)
    }
}

final class CompanionClientTests: XCTestCase {
    private func makeClient(responder: @escaping @Sendable (Data) -> [Data]) -> (CompanionClient, FakeTransport) {
        let transport = FakeTransport()
        transport.responder = responder
        return (CompanionClient(transport: transport), transport)
    }

    func testHandshakeReturnsSessionInfo() async throws {
        let selfData = Fixtures.selfInfoFrame().data
        let deviceData = Fixtures.deviceInfoFrame().data
        let (client, transport) = makeClient { data in
            switch data.first {
            case CompanionCommandCode.appStart.rawValue: [selfData]
            case CompanionCommandCode.deviceQuery.rawValue: [deviceData]
            default: []
            }
        }

        let session = try await client.handshake()
        XCTAssertEqual(session.selfInfo.nodeName, "Test Node")
        XCTAssertEqual(session.deviceInfo.manufacturerModel, "Wio Tracker L1 Pro")

        let codes = transport.written.compactMap { $0.first }
        XCTAssertEqual(codes, [1, 22]) // AppStart before DeviceQuery
    }

    func testDeviceErrorIsThrown() async {
        let (client, _) = makeClient { _ in [Data([1, 2])] } // PACKET_ERROR / not found
        do {
            _ = try await client.batteryAndStorage()
            XCTFail("expected deviceError")
        } catch CompanionClientError.deviceError(let code, let raw) {
            XCTAssertEqual(code, .notFound)
            XCTAssertEqual(raw, 2)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testTimeout() async {
        let (client, _) = makeClient { _ in [] }
        do {
            _ = try await client.perform(CompanionCommand.getBatteryAndStorage(), expected: [12], timeout: .milliseconds(100))
            XCTFail("expected timeout")
        } catch CompanionClientError.timeout(let code) {
            XCTAssertEqual(code, 20)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testPushFramesAreRoutedToPushStream() async throws {
        let (client, transport) = makeClient { _ in [] }
        var iterator = await client.pushes.makeAsyncIterator()
        transport.emit(Data([0x83])) // PUSH_CODE_MSG_WAITING
        let frame = await iterator.next()
        XCTAssertEqual(frame?.code, 0x83)
    }
}
