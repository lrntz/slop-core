import Foundation
import SlopCoreKit
import Observation

/// Drives scanning, PIN pairing, the protocol handshake, and disconnects.
@MainActor
@Observable
final class ConnectionViewModel {
    enum Phase: Equatable {
        case idle
        case scanning
        case connecting
        case awaitingPairing
        case handshaking
        case connected
        case failed(String)

        var label: String {
            switch self {
            case .idle: "Not connected"
            case .scanning: "Scanning…"
            case .connecting: "Connecting…"
            case .awaitingPairing: "Waiting for pairing…"
            case .handshaking: "Connected — starting session…"
            case .connected: "Connected"
            case .failed: "Connection failed"
            }
        }

        var isBusy: Bool {
            switch self {
            case .scanning, .connecting, .awaitingPairing, .handshaking: true
            default: false
            }
        }

        /// True while a connection attempt is in flight (scanning does not count:
        /// tapping Connect on a discovered device stops the scan first).
        var isConnecting: Bool {
            switch self {
            case .connecting, .awaitingPairing, .handshaking, .connected: true
            default: false
            }
        }
    }

    private(set) var phase: Phase = .idle
    private(set) var devices: [DiscoveredDevice] = []
    private(set) var session: SessionInfo?
    private(set) var battery: BatteryInfo?
    private(set) var connectedDeviceName: String?
    /// Non-fatal problems (e.g. battery refresh) safe to show alongside content.
    private(set) var notice: String?

    @ObservationIgnored private let transport: CoreBluetoothTransport
    @ObservationIgnored private var client: CompanionClient?
    @ObservationIgnored private var scanTask: Task<Void, Never>?

    /// The active companion protocol client, or nil when disconnected.
    /// Feature view-models use this to issue commands (contacts, messages, channels).
    var companionClient: CompanionClient? { client }

    private let lastDeviceIDKey = "lastCompanionPeripheralID"
    private let lastDeviceNameKey = "lastCompanionName"

    var lastDeviceName: String? {
        UserDefaults.standard.string(forKey: lastDeviceNameKey)
    }

    var isConnected: Bool { phase == .connected && session != nil }

    init(transport: CoreBluetoothTransport? = nil) {
        self.transport = transport ?? CoreBluetoothTransport()
        self.transport.onPairingRequired = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, phase == .connecting || phase == .handshaking else { return }
                phase = .awaitingPairing
            }
        }
    }

    // MARK: - Scanning

    func startScan() {
        guard scanTask == nil else { return }
        notice = nil
        phase = .scanning
        scanTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let stream = try await transport.startScan()
                for await found in stream {
                    devices = found
                }
            } catch {
                if phase == .scanning {
                    phase = .failed(Self.describe(error))
                }
            }
            scanTask = nil
            if phase == .scanning {
                phase = .idle
            }
        }
    }

    func stopScan() {
        transport.stopScan()
        scanTask?.cancel()
        scanTask = nil
        if phase == .scanning {
            phase = .idle
        }
    }

    // MARK: - Connecting

    func connect(to device: DiscoveredDevice) async {
        stopScan()
        notice = nil
        phase = .connecting
        do {
            try await transport.connect(to: device)
            phase = .handshaking
            try await finishHandshake(peripheralID: device.id, displayName: device.name)
        } catch {
            phase = .failed(Self.describe(error))
        }
    }

    func reconnectToLastDevice() async {
        guard let stored = UserDefaults.standard.string(forKey: lastDeviceIDKey),
              let id = UUID(uuidString: stored)
        else { return }
        stopScan()
        notice = nil
        phase = .connecting
        do {
            try await transport.connectToKnownPeripheral(id: id)
            phase = .handshaking
            try await finishHandshake(peripheralID: id, displayName: lastDeviceName ?? "MeshCore companion")
        } catch {
            phase = .failed(Self.describe(error))
        }
    }

    func disconnect() {
        transport.disconnect()
        client = nil
        session = nil
        battery = nil
        connectedDeviceName = nil
        phase = .idle
    }

    func forgetLastDevice() {
        UserDefaults.standard.removeObject(forKey: lastDeviceIDKey)
        UserDefaults.standard.removeObject(forKey: lastDeviceNameKey)
    }

    func refreshBattery() async {
        guard let client else { return }
        do {
            battery = try await client.batteryAndStorage()
            notice = nil
        } catch {
            notice = Self.describe(error)
        }
    }

    // MARK: - Internals

    private func finishHandshake(peripheralID: UUID, displayName: String) async throws {
        let newClient = CompanionClient(transport: transport)
        client = newClient
        let result = try await newClient.handshake()
        session = result
        connectedDeviceName = displayName
        UserDefaults.standard.set(peripheralID.uuidString, forKey: lastDeviceIDKey)
        UserDefaults.standard.set(displayName, forKey: lastDeviceNameKey)
        // Best effort only: firmware rejects times behind its RTC clock.
        try? await newClient.setDeviceTime()
        phase = .connected
        await refreshBattery()
    }

    /// Seeds fake state so SwiftUI previews can screenshot populated states.
    /// (Not DEBUG-gated: preview hosts are compiled in all configurations.)
    func simulateScanningForPreview(devices: [DiscoveredDevice]) {
        phase = .scanning
        self.devices = devices
    }

    func simulateAwaitingPairingForPreview() {
        phase = .awaitingPairing
    }

    func simulateConnectedForPreview(session: SessionInfo, battery: BatteryInfo, deviceName: String) {
        phase = .connected
        self.session = session
        self.battery = battery
        connectedDeviceName = deviceName
    }

    private static func describe(_ error: Error) -> String {
        if let transportError = error as? MeshTransportError {
            return transportError.message
        }
        if let clientError = error as? CompanionClientError {
            return clientError.message
        }
        return error.localizedDescription
    }
}
