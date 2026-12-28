import Foundation

public enum CompanionClientError: Error, Equatable {
    case timeout(commandCode: UInt8)
    case deviceError(code: CompanionErrorCode?, rawCode: UInt8?)
    case malformedFrame(String)
    case unexpectedFrame(CompanionFrame)
    case transport(String)
    case commandAlreadyInFlight

    public var message: String {
        switch self {
        case .timeout(let code):
            "The companion did not reply to command 0x\(String(code, radix: 16)) in time."
        case .deviceError(let code, _):
            code?.localizedDescriptionText ?? "The companion reported an error."
        case .malformedFrame(let detail):
            "Malformed response from companion: \(detail)"
        case .unexpectedFrame:
            "Unexpected response from companion."
        case .transport(let detail):
            detail
        case .commandAlreadyInFlight:
            "Another command is still awaiting its response."
        }
    }
}

/// Result of the connection handshake (AppStart + DeviceQuery).
public struct SessionInfo: Sendable, Equatable {
    public let selfInfo: SelfInfo
    public let deviceInfo: DeviceInfo

    public init(selfInfo: SelfInfo, deviceInfo: DeviceInfo) {
        self.selfInfo = selfInfo
        self.deviceInfo = deviceInfo
    }
}

/// Serialized request/response client for the MeshCore companion protocol.
///
/// One command is in flight at a time (the firmware expects that).
/// Unsolicited push frames (code >= 0x80) are re-published on `pushes`
/// — a single-subscriber stream owned by the app layer.
public actor CompanionClient {
    private struct Pending {
        let id: UUID
        let commandCode: UInt8
        let expectedCodes: Set<UInt8>
        let continuation: CheckedContinuation<CompanionFrame, Error>
    }

    private let transport: MeshTransport
    private var pending: Pending?
    private var receiveTask: Task<Void, Never>?

    private var pushContinuation: AsyncStream<CompanionFrame>.Continuation?
    public let pushes: AsyncStream<CompanionFrame>

    public init(transport: MeshTransport) {
        self.transport = transport
        let (stream, continuation) = AsyncStream<CompanionFrame>.makeStream()
        pushes = stream
        pushContinuation = continuation
        receiveTask = Task { [weak self] in
            for await data in transport.frames {
                guard let self else { return }
                await self.handle(data: data)
            }
        }
    }

    // MARK: - Handshake (issue #5)

    /// Documented init sequence: AppStart → SelfInfo, then DeviceQuery → DeviceInfo.
    public func handshake(appName: String = "SlopCore") async throws -> SessionInfo {
        let selfInfo = try await appStart(appName: appName)
        let deviceInfo = try await deviceQuery()
        return SessionInfo(selfInfo: selfInfo, deviceInfo: deviceInfo)
    }

    public func appStart(appName: String = "SlopCore") async throws -> SelfInfo {
        let frame = try await perform(
            CompanionCommand.appStart(appName: appName),
            expected: [CompanionResponseCode.selfInfo.rawValue]
        )
        return try SelfInfo(frame: frame)
    }

    public func deviceQuery() async throws -> DeviceInfo {
        let frame = try await perform(
            CompanionCommand.deviceQuery(),
            expected: [CompanionResponseCode.deviceInfo.rawValue]
        )
        return try DeviceInfo(frame: frame)
    }

    /// Best-effort: the firmware rejects times earlier than its RTC clock,
    /// so callers should treat failure here as non-fatal.
    public func setDeviceTime(_ date: Date = Date()) async throws {
        _ = try await perform(
            CompanionCommand.setDeviceTime(date),
            expected: [CompanionResponseCode.ok.rawValue]
        )
    }

    public func batteryAndStorage() async throws -> BatteryInfo {
        let frame = try await perform(
            CompanionCommand.getBatteryAndStorage(),
            expected: [CompanionResponseCode.batteryAndStorage.rawValue]
        )
        return try BatteryInfo(frame: frame)
    }

    /// Current firmware replies PACKET_OK to channel text sends.
    public func sendChannelText(channelIndex: UInt8, text: String, timestamp: Date = Date()) async throws {
        _ = try await perform(
            CompanionCommand.sendChannelText(channelIndex: channelIndex, text: text, timestamp: timestamp),
            expected: [CompanionResponseCode.ok.rawValue]
        )
    }

    // MARK: - Core request/response

    /// Send one command and await the first response whose code is in `expected`.
    /// A `PACKET_ERROR` reply resumes by throwing `deviceError`.
    public func perform(
        _ data: Data,
        expected: Set<UInt8>,
        timeout: Duration = .seconds(10)
    ) async throws -> CompanionFrame {
        guard pending == nil else { throw CompanionClientError.commandAlreadyInFlight }
        guard let commandCode = data.first else {
            throw CompanionClientError.malformedFrame("refusing to send an empty command")
        }

        let id = UUID()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CompanionFrame, Error>) in
            pending = Pending(id: id, commandCode: commandCode, expectedCodes: expected, continuation: continuation)

            Task { [weak self] in
                guard let self else { return }
                do {
                    try await transport.write(data)
                } catch {
                    await self.failPending(id: id, with: error)
                }
            }
            Task { [weak self] in
                try? await Task.sleep(for: timeout)
                await self?.expirePending(id: id)
            }
        }
    }

    private func failPending(id: UUID, with error: Error) {
        guard let current = pending, current.id == id else { return }
        pending = nil
        let message = (error as? MeshTransportError)?.message ?? "\(error)"
        current.continuation.resume(throwing: CompanionClientError.transport(message))
    }

    private func expirePending(id: UUID) {
        guard let current = pending, current.id == id else { return }
        pending = nil
        current.continuation.resume(throwing: CompanionClientError.timeout(commandCode: current.commandCode))
    }

    private func handle(data: Data) {
        guard let frame = CompanionFrame(data: data) else { return }

        if frame.code == CompanionResponseCode.error.rawValue {
            let raw = frame.payload.first
            let mapped = raw.flatMap(CompanionErrorCode.init(rawValue:))
            if let current = pending {
                pending = nil
                current.continuation.resume(throwing: CompanionClientError.deviceError(code: mapped, rawCode: raw))
            }
            return
        }

        if frame.isPush {
            pushContinuation?.yield(frame)
            return
        }

        guard let current = pending, current.expectedCodes.contains(frame.code) else {
            // Late or unsolicited reply — nothing is waiting for it.
            return
        }
        pending = nil
        current.continuation.resume(returning: frame)
    }
}
