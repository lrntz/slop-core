import Foundation

/// A peripheral found while scanning for MeshCore companions.
public struct DiscoveredDevice: Sendable, Hashable, Identifiable {
    /// Transport handle (CoreBluetooth peripheral identifier on macOS).
    public let id: UUID
    public let name: String
    public let rssi: Int

    public init(id: UUID, name: String, rssi: Int) {
        self.id = id
        self.name = name
        self.rssi = rssi
    }
}

public enum MeshTransportError: Error, Equatable {
    case bluetoothUnavailable
    case bluetoothUnauthorized
    case notConnected
    case frameTooLarge(limit: Int, actual: Int)
    case insufficientEncryption
    case connectionFailed(String)
    case cancelled

    public var message: String {
        switch self {
        case .bluetoothUnavailable: "Bluetooth is unavailable. Turn Bluetooth on and try again."
        case .bluetoothUnauthorized: "Bluetooth permission was denied. Allow it in System Settings › Privacy & Security › Bluetooth."
        case .notConnected: "The companion is not connected."
        case .frameTooLarge(let limit, let actual): "Frame of \(actual) bytes exceeds the \(limit)-byte limit."
        case .insufficientEncryption: "Pairing with the device did not complete."
        case .connectionFailed(let detail): "Connection failed: \(detail)"
        case .cancelled: "Cancelled."
        }
    }
}

extension MeshTransportError: LocalizedError {
    public var errorDescription: String? { message }
}

/// Byte transport for companion-protocol frames.
///
/// Implementations deliver exactly one protocol frame per `yieldFrame` and
/// accept exactly one frame per `write` — transports must never fragment or
/// coalesce frames (BLE GATT boundaries already delimit them).
public protocol MeshTransport: AnyObject, Sendable {
    /// Stream of raw frames received from the radio.
    var frames: AsyncStream<Data> { get }

    /// Called when an operation is blocked on BLE pairing/encryption,
    /// i.e. macOS may be showing its system PIN dialog right now.
    var onPairingRequired: (@Sendable () -> Void)? { get set }

    /// Called when an established connection drops unexpectedly (not via
    /// `disconnect()`), so the app layer can schedule a reconnect.
    var onDisconnected: (@Sendable () -> Void)? { get set }

    /// Scan and report the current result set whenever it changes.
    func startScan() async throws -> AsyncStream<[DiscoveredDevice]>
    func stopScan()

    /// Connect and enable notifications (this is where first-time pairing happens).
    func connect(to device: DiscoveredDevice) async throws

    /// Reconnect to a previously seen peripheral by identifier, if still known.
    func connectToKnownPeripheral(id: UUID) async throws

    /// Write one complete frame. Throws if the frame exceeds the negotiated MTU.
    func write(_ data: Data) async throws

    func disconnect()
}
