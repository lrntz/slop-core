import Foundation
import Observation
import SlopCoreKit

/// Manages message sync (direct + channel) and sending.
/// Drains the radio's queue on connect, listens for pushes, supports sending DMs/channel texts.
@MainActor
@Observable
final class MessagesViewModel {
    private(set) var directMessages: [ContactMessage] = []
    private(set) var channelMessages: [ChannelMessage] = []
    private(set) var isLoading = false
    private(set) var lastError: String?
    private(set) var sendConfirmation: SentMessageInfo?

    @ObservationIgnored private weak var connectionVM: ConnectionViewModel?
    @ObservationIgnored private let client: CompanionClient?
    @ObservationIgnored private var pushTask: Task<Void, Never>?

    init(connectionVM: ConnectionViewModel) {
        self.connectionVM = connectionVM
        self.client = connectionVM.companionClient
        startListeningForPushes()
    }

    deinit {
        pushTask?.cancel()
    }

    /// Drain all queued messages from the radio.
    func drainMessages() async {
        guard let client else {
            lastError = "Not connected."
            return
        }

        isLoading = true
        lastError = nil
        do {
            let drained = try await client.drainMessages(maximum: 128)
            // Separate direct vs channel messages.
            for synced in drained {
                switch synced {
                case .contact(let msg):
                    if !directMessages.contains(where: { $0.timestamp == msg.timestamp && $0.text == msg.text }) {
                        directMessages.append(msg)
                    }
                case .channel(let msg):
                    if !channelMessages.contains(where: { $0.timestamp == msg.timestamp && $0.channelIndex == msg.channelIndex && $0.text == msg.text }) {
                        channelMessages.append(msg)
                    }
                case .channelData(_):
                    // Binary datagrams — skip for now; UI only shows text.
                    break
                }
            }
            // Sort by timestamp descending.
            directMessages.sort { $0.timestamp > $1.timestamp }
            channelMessages.sort { $0.timestamp > $1.timestamp }
            isLoading = false
        } catch {
            isLoading = false
            lastError = Self.describe(error)
        }
    }

    /// Send a direct text message to a contact (by full public key).
    func sendDirect(to publicKey: Data, text: String) async throws -> SentMessageInfo {
        guard let client else {
            throw CompanionClientError.transport("Not connected.")
        }
        let result = try await client.sendTextMessage(toPublicKey: publicKey, text: text)
        sendConfirmation = result
        return result
    }

    /// Send a channel text message.
    func sendChannel(channelIndex: UInt8, text: String) async throws {
        guard let client else {
            throw CompanionClientError.transport("Not connected.")
        }
        try await client.sendChannelText(channelIndex: channelIndex, text: text)
    }

    private func startListeningForPushes() {
        guard let client else { return }
        pushTask = Task { @MainActor [weak self] in
            guard let self else { return }
            // Access the pushes stream from the actor context.
            let pushStream = await client.pushes
            for await frame in pushStream {
                guard let event = try? CompanionPushEvent(frame: frame) else { continue }
                switch event {
                case .messageWaiting:
                    // Queue has data; drain on next opportunity.
                    Task { await self.drainMessages() }
                default:
                    // Other pushes not handled here yet.
                    break
                }
            }
        }
    }

    private static func describe(_ error: Error) -> String {
        if let clientError = error as? CompanionClientError {
            return clientError.message
        }
        return error.localizedDescription
    }
}