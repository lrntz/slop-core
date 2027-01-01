import Foundation
import os

public enum CompanionClientError: Error, Equatable {
    case timeout(commandCode: UInt8)
    case deviceError(code: CompanionErrorCode?, rawCode: UInt8?)
    case malformedFrame(String)
    case unexpectedFrame(CompanionFrame)
    case transport(String)
    case commandAlreadyInFlight
    case illegalArgument(String)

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
        case .illegalArgument(let detail):
            detail
        }
    }
}

extension CompanionClientError: LocalizedError {
    public var errorDescription: String? { message }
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
/// — a single-subscriber stream owned by the app layer. Parse them with
/// `CompanionPushEvent.init(frame:)`.
///
/// Logging: only command/response codes and counts are logged, never
/// frame payloads — payloads can carry channel secrets, message text,
/// or key material.
public actor CompanionClient {
    private enum PendingKind {
        case single(expected: Set<UInt8>, continuation: CheckedContinuation<CompanionFrame, Error>)
        case contacts(continuation: CheckedContinuation<ContactsSyncResult, Error>)
    }

    private struct Pending {
        let id: UUID
        let commandCode: UInt8
        let kind: PendingKind
        let timeout: Duration
        var timeoutTask: Task<Void, Never>?

        // Contacts-enumeration state (kind == .contacts only).
        var contactsStarted = false
        var contactsTotalCount: UInt32 = 0
        var collectedContacts: [Contact] = []
    }

    private let log = Logger(subsystem: "com.github.lrntz.slopcorekit", category: "CompanionClient")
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

    public func currentDeviceTime() async throws -> Date {
        let frame = try await perform(
            CompanionCommand.getDeviceTime(),
            expected: [CompanionResponseCode.currentTime.rawValue]
        )
        var reader = ByteReader(frame.payload)
        guard let seconds = reader.readUInt32LE() else {
            throw CompanionClientError.malformedFrame("CurrentTime: truncated frame")
        }
        return Date(timeIntervalSince1970: Double(seconds))
    }

    public func batteryAndStorage() async throws -> BatteryInfo {
        let frame = try await perform(
            CompanionCommand.getBatteryAndStorage(),
            expected: [CompanionResponseCode.batteryAndStorage.rawValue]
        )
        return try BatteryInfo(frame: frame)
    }

    // MARK: - Contacts (issue #8)

    /// Enumerate contacts: `RESP_CODE_CONTACTS_START`, zero or more
    /// `RESP_CODE_CONTACT` frames, then `RESP_CODE_END_OF_CONTACTS`.
    ///
    /// With a `since` cursor only contacts modified after it are sent, but
    /// the START count still reports the radio's total. The inactivity
    /// timeout resets on every contact frame (the firmware drips contacts
    /// one per main-loop iteration).
    public func getContacts(
        since: UInt32? = nil,
        timeout: Duration = .seconds(30)
    ) async throws -> ContactsSyncResult {
        try await performContactsEnumeration(
            CompanionCommand.getContacts(since: since),
            timeout: timeout
        )
    }

    /// Single contact by full public key (`CMD_GET_CONTACT_BY_KEY`).
    public func getContactByKey(_ publicKey: Data) async throws -> Contact {
        guard publicKey.count == 32 else {
            throw CompanionClientError.illegalArgument("A contact public key must be 32 bytes.")
        }
        let frame = try await perform(
            CompanionCommand.getContactByKey(publicKey),
            expected: [CompanionResponseCode.contact.rawValue]
        )
        return try Contact(frame: frame)
    }

    /// Forget the known return path to a contact (next message floods).
    public func resetPath(publicKey: Data) async throws {
        guard publicKey.count == 32 else {
            throw CompanionClientError.illegalArgument("A contact public key must be 32 bytes.")
        }
        _ = try await perform(
            CompanionCommand.resetPath(publicKey: publicKey),
            expected: [CompanionResponseCode.ok.rawValue]
        )
    }

    /// Remove a contact from the radio.
    public func removeContact(publicKey: Data) async throws {
        guard publicKey.count == 32 else {
            throw CompanionClientError.illegalArgument("A contact public key must be 32 bytes.")
        }
        _ = try await perform(
            CompanionCommand.removeContact(publicKey: publicKey),
            expected: [CompanionResponseCode.ok.rawValue]
        )
    }

    // MARK: - Channels (issues #10, #11)

    public func getChannel(index: UInt8) async throws -> ChannelInfo {
        let frame = try await perform(
            CompanionCommand.getChannel(index: index),
            expected: [CompanionResponseCode.channelInfo.rawValue]
        )
        return try ChannelInfo(frame: frame)
    }

    /// Fetch every channel slot (`0 ..< maxChannels` from `DeviceInfo`).
    /// Boards ship with 1, 8 or 40 slots — never assume 8.
    public func fetchChannels(maxChannels: Int) async throws -> [ChannelInfo] {
        guard (0 ... 255).contains(maxChannels) else {
            throw CompanionClientError.illegalArgument("Channel count \(maxChannels) is out of range.")
        }
        var result: [ChannelInfo] = []
        result.reserveCapacity(maxChannels)
        for index in 0 ..< maxChannels {
            result.append(try await getChannel(index: UInt8(index)))
        }
        return result
    }

    /// Create/overwrite a channel slot, or delete it with an empty name and
    /// an all-zero secret. A named slot with an all-zero secret is refused:
    /// its hash would be a globally known value, not a private channel.
    public func setChannel(index: UInt8, name: String, secret: Data) async throws {
        guard secret.count == ChannelSecret.byteCount else {
            throw CompanionClientError.illegalArgument("A channel secret must be 16 bytes.")
        }
        guard name.utf8.count <= 32 else {
            throw CompanionClientError.illegalArgument("A channel name must fit in 32 UTF-8 bytes.")
        }
        if name.isEmpty {
            // Deleting a slot is the one legitimate all-zero-secret form.
        } else if ChannelSecret.isAllZero(secret) {
            throw CompanionClientError.illegalArgument(
                "A named channel needs a real secret; an all-zero secret is a well-known key, not a private channel."
            )
        }
        _ = try await perform(
            CompanionCommand.setChannel(index: index, name: name, secret: secret),
            expected: [CompanionResponseCode.ok.rawValue]
        )
    }

    // MARK: - Messaging (issues #9, #10)

    /// Send a direct message; the radio replies `RESP_CODE_SENT`.
    /// Delivery confirmation for flood-routed messages arrives later as
    /// the `PUSH_CODE_SEND_CONFIRMED` push carrying `expectedAck`.
    public func sendTextMessage(
        toPublicKey publicKey: Data,
        text: String,
        timestamp: Date = Date(),
        attempt: UInt8 = 0
    ) async throws -> SentMessageInfo {
        guard publicKey.count == 32 else {
            throw CompanionClientError.illegalArgument("A contact public key must be 32 bytes.")
        }
        try Self.validateText(text)
        let frame = try await perform(
            CompanionCommand.sendTextMessage(
                toPublicKey: publicKey,
                text: text,
                timestamp: timestamp,
                attempt: attempt
            ),
            expected: [CompanionResponseCode.sent.rawValue]
        )
        return try SentMessageInfo(frame: frame)
    }

    /// Send a plain channel text message. The firmware replies PACKET_OK.
    public func sendChannelText(channelIndex: UInt8, text: String, timestamp: Date = Date()) async throws {
        try Self.validateText(text)
        _ = try await perform(
            CompanionCommand.sendChannelText(channelIndex: channelIndex, text: text, timestamp: timestamp),
            expected: [CompanionResponseCode.ok.rawValue]
        )
    }

    /// Take the next queued message off the radio (`CMD_SYNC_NEXT_MESSAGE`),
    /// or nil when the queue is empty (`RESP_CODE_NO_MORE_MSGS`).
    public func syncNextMessage(timeout: Duration = .seconds(10)) async throws -> SyncedMessage? {
        let frame = try await perform(
            CompanionCommand.syncNextMessage(),
            expected: [
                CompanionResponseCode.contactMessageReceived.rawValue,
                CompanionResponseCode.channelMessageReceived.rawValue,
                CompanionResponseCode.contactMessageReceivedV3.rawValue,
                CompanionResponseCode.channelMessageReceivedV3.rawValue,
                CompanionResponseCode.channelDataReceived.rawValue,
                CompanionResponseCode.noMoreMessages.rawValue,
            ],
            timeout: timeout
        )
        if frame.code == CompanionResponseCode.noMoreMessages.rawValue { return nil }
        return try SyncedMessage(frame: frame)
    }

    /// Drain the radio's offline queue until it reports no more messages.
    public func drainMessages(maximum: Int = 128) async throws -> [SyncedMessage] {
        var drained: [SyncedMessage] = []
        while drained.count < maximum {
            guard let message = try await syncNextMessage() else { break }
            drained.append(message)
        }
        return drained
    }

    private static func validateText(_ text: String) throws {
        guard !text.isEmpty else {
            throw CompanionClientError.illegalArgument("Message text is empty.")
        }
        guard text.utf8.count <= SlopCoreKit.maxTextUTF8Bytes else {
            throw CompanionClientError.illegalArgument(
                "Message is \(text.utf8.count) UTF-8 bytes; the radio limit is \(SlopCoreKit.maxTextUTF8Bytes) bytes."
            )
        }
    }

    // MARK: - Adverts & radio settings (issues #12, #13)

    /// Broadcast this node's advert (zero-hop or flooded).
    public func sendSelfAdvert(flood: Bool) async throws {
        _ = try await perform(
            CompanionCommand.sendSelfAdvert(flood: flood),
            expected: [CompanionResponseCode.ok.rawValue]
        )
    }

    public func setAdvertName(_ name: String) async throws {
        guard !name.isEmpty, name.utf8.count <= 31 else {
            throw CompanionClientError.illegalArgument("A node name must be 1–31 UTF-8 bytes.")
        }
        _ = try await perform(
            CompanionCommand.setAdvertName(name),
            expected: [CompanionResponseCode.ok.rawValue]
        )
    }

    public func setAdvertLatLon(latitude: Double, longitude: Double) async throws {
        guard latitude.isFinite, (-90.0 ... 90.0).contains(latitude),
              longitude.isFinite, (-180.0 ... 180.0).contains(longitude)
        else {
            throw CompanionClientError.illegalArgument("Latitude must be −90…90 and longitude −180…180.")
        }
        _ = try await perform(
            CompanionCommand.setAdvertLatLon(latitude: latitude, longitude: longitude),
            expected: [CompanionResponseCode.ok.rawValue]
        )
    }

    /// Radio parameters. Ranges mirror the firmware's own validation;
    /// parameter changes are applied by the firmware immediately.
    public func setRadioParams(
        frequencyMHz: Double,
        bandwidthKHz: Double,
        spreadingFactor: UInt8,
        codingRate: UInt8,
        clientRepeat: Bool? = nil
    ) async throws {
        guard (150.0 ... 2500.0).contains(frequencyMHz),
              (7.0 ... 500.0).contains(bandwidthKHz),
              (5 ... 12).contains(spreadingFactor),
              (5 ... 8).contains(codingRate)
        else {
            throw CompanionClientError.illegalArgument(
                "Radio parameters out of range (freq 150–2500 MHz, bandwidth 7–500 kHz, SF 5–12, CR 5–8)."
            )
        }
        _ = try await perform(
            CompanionCommand.setRadioParams(
                frequencyMHz: frequencyMHz,
                bandwidthKHz: bandwidthKHz,
                spreadingFactor: spreadingFactor,
                codingRate: codingRate,
                clientRepeat: clientRepeat
            ),
            expected: [CompanionResponseCode.ok.rawValue]
        )
    }

    /// TX power in dBm. The firmware enforces ≥ −9 and its board maximum.
    public func setRadioTXPower(_ powerDBm: Int8) async throws {
        guard powerDBm >= -9 else {
            throw CompanionClientError.illegalArgument("TX power must be at least −9 dBm.")
        }
        _ = try await perform(
            CompanionCommand.setRadioTXPower(powerDBm),
            expected: [CompanionResponseCode.ok.rawValue]
        )
    }

    public func setTuningParams(_ params: TuningParams) async throws {
        _ = try await perform(
            CompanionCommand.setTuningParams(params),
            expected: [CompanionResponseCode.ok.rawValue]
        )
    }

    public func getTuningParams() async throws -> TuningParams {
        let frame = try await perform(
            CompanionCommand.getTuningParams(),
            expected: [CompanionResponseCode.tuningParams.rawValue]
        )
        return try TuningParams(frame: frame)
    }

    public func setOtherParams(
        manualAddContacts: UInt8,
        telemetryMode: UInt8? = nil,
        advertLocationPolicy: UInt8? = nil,
        multiACKs: UInt8? = nil
    ) async throws {
        _ = try await perform(
            CompanionCommand.setOtherParams(
                manualAddContacts: manualAddContacts,
                telemetryMode: telemetryMode,
                advertLocationPolicy: advertLocationPolicy,
                multiACKs: multiACKs
            ),
            expected: [CompanionResponseCode.ok.rawValue]
        )
    }

    /// Path hash mode: 0, 1 or 2 (firmware rejects ≥ 3).
    public func setPathHashMode(_ mode: UInt8) async throws {
        guard mode <= 2 else {
            throw CompanionClientError.illegalArgument("Path hash mode must be 0, 1 or 2.")
        }
        _ = try await perform(
            CompanionCommand.setPathHashMode(mode),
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
            pending = Pending(
                id: id,
                commandCode: commandCode,
                kind: .single(expected: expected, continuation: continuation),
                timeout: timeout
            )
            scheduleWrite(data, id: id)
        }
    }

    private func performContactsEnumeration(
        _ data: Data,
        timeout: Duration
    ) async throws -> ContactsSyncResult {
        guard pending == nil else { throw CompanionClientError.commandAlreadyInFlight }
        guard let commandCode = data.first else {
            throw CompanionClientError.malformedFrame("refusing to send an empty command")
        }

        let id = UUID()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ContactsSyncResult, Error>) in
            pending = Pending(
                id: id,
                commandCode: commandCode,
                kind: .contacts(continuation: continuation),
                timeout: timeout
            )
            scheduleWrite(data, id: id)
        }
    }

    /// Actor-isolated: installs the timeout and kicks off the write.
    private func scheduleWrite(_ data: Data, id: UUID) {
        log.debug("TX command code=\(Int(data.first ?? 0), privacy: .public) bytes=\(data.count, privacy: .public)")
        restartTimeout(id: id)
        Task { [weak self] in
            guard let self else { return }
            do {
                try await transport.write(data)
            } catch {
                await self.failPending(id: id, with: error)
            }
        }
    }

    private func restartTimeout(id: UUID) {
        guard let current = pending, current.id == id else { return }
        current.timeoutTask?.cancel()
        pending?.timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: current.timeout)
            await self?.expirePending(id: id)
        }
    }

    private func failPending(id: UUID, with error: Error) {
        guard pending?.id == id else { return }
        let message = (error as? MeshTransportError)?.message ?? "\(error)"
        resumePendingThrowing(CompanionClientError.transport(message))
    }

    private func expirePending(id: UUID) {
        guard let current = pending, current.id == id else { return }
        resumePendingThrowing(CompanionClientError.timeout(commandCode: current.commandCode))
    }

    private func resumePendingThrowing(_ error: Error) {
        guard let current = pending else { return }
        pending = nil
        current.timeoutTask?.cancel()
        switch current.kind {
        case .single(_, let continuation):
            continuation.resume(throwing: error)
        case .contacts(let continuation):
            continuation.resume(throwing: error)
        }
    }

    private func handle(data: Data) {
        guard let frame = CompanionFrame(data: data) else { return }

        if frame.code == CompanionResponseCode.error.rawValue {
            let raw = frame.payload.first
            let mapped = raw.flatMap(CompanionErrorCode.init(rawValue:))
            log.debug("RX error code=\(String(describing: raw), privacy: .public)")
            resumePendingThrowing(CompanionClientError.deviceError(code: mapped, rawCode: raw))
            return
        }

        if frame.isPush {
            pushContinuation?.yield(frame)
            return
        }

        guard let current = pending else {
            // Late or unsolicited reply — nothing is waiting for it.
            return
        }

        switch current.kind {
        case .single(let expected, let continuation):
            guard expected.contains(frame.code) else { return }
            pending = nil
            current.timeoutTask?.cancel()
            log.debug("RX response code=\(Int(frame.code), privacy: .public)")
            continuation.resume(returning: frame)

        case .contacts(let continuation):
            handleContactsFrame(frame, continuation: continuation)
        }
    }

    private func handleContactsFrame(
        _ frame: CompanionFrame,
        continuation: CheckedContinuation<ContactsSyncResult, Error>
    ) {
        switch frame.code {
        case CompanionResponseCode.contactsStart.rawValue:
            var reader = ByteReader(frame.payload)
            guard let count = reader.readUInt32LE() else {
                resumePendingThrowing(CompanionClientError.malformedFrame("ContactsStart: truncated frame"))
                return
            }
            pending?.contactsStarted = true
            pending?.contactsTotalCount = count
            log.debug("RX contacts-start total=\(Int(count), privacy: .public)")

        case CompanionResponseCode.contact.rawValue:
            guard pending?.contactsStarted == true else { return }
            do {
                let contact = try Contact(frame: frame)
                pending?.collectedContacts.append(contact)
                // Contacts drip in one per firmware loop iteration; every
                // frame proves the radio is alive, so push the deadline out.
                if let pending {
                    restartTimeout(id: pending.id)
                }
            } catch {
                resumePendingThrowing(error)
            }

        case CompanionResponseCode.endOfContacts.rawValue:
            guard pending?.contactsStarted == true else { return }
            var reader = ByteReader(frame.payload)
            guard let mostRecent = reader.readUInt32LE() else {
                resumePendingThrowing(CompanionClientError.malformedFrame("EndOfContacts: truncated frame"))
                return
            }
            guard let finished = pending else { return }
            pending = nil
            finished.timeoutTask?.cancel()
            log.debug("RX contacts-end count=\(finished.collectedContacts.count, privacy: .public)")
            continuation.resume(returning: ContactsSyncResult(
                contacts: finished.collectedContacts,
                totalCount: finished.contactsTotalCount,
                mostRecentLastModified: mostRecent
            ))

        default:
            // Unrelated reply arriving mid-enumeration is ignored; pushes
            // are routed separately in `handle(data:)`.
            return
        }
    }
}
