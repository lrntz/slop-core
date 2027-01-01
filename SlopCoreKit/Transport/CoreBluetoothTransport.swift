import CoreBluetooth
import Foundation
import os

/// CoreBluetooth implementation of `MeshTransport` for MeshCore companions.
///
/// Pairing: MeshCore characteristics require encrypted access with MITM
/// protection, so the first notification/write attempt triggers bonding.
/// CoreBluetooth has no passkey API — macOS shows its system pairing dialog
/// for the user to type the PIN displayed on the radio (e.g. the OLED of a
/// Seeed Wio Tracker L1 Pro). If that fails with "insufficient encryption",
/// the operation is retried, which re-prompts.
@MainActor
public final class CoreBluetoothTransport: NSObject, MeshTransport {
    private let log = Logger(subsystem: "com.github.lrntz.slopcorekit", category: "BLETransport")

    private lazy var central: CBCentralManager = CBCentralManager(
        delegate: self,
        queue: .main,
        options: [CBCentralManagerOptionShowPowerAlertKey: true]
    )

    private let (frameStream, frameContinuation) = AsyncStream<Data>.makeStream()
    public var frames: AsyncStream<Data> { frameStream }

    public var onPairingRequired: (@Sendable () -> Void)?

    public var onDisconnected: (@Sendable () -> Void)?

    /// Set by `disconnect()` so the resulting delegate callback is not
    /// reported as an unexpected drop.
    private var disconnectRequestedByUser = false

    // Scanning
    private var scanContinuation: AsyncStream<[DiscoveredDevice]>.Continuation?
    private var knownPeripherals: [UUID: CBPeripheral] = [:]
    private var discovered: [UUID: DiscoveredDevice] = [:]
    private var scanRequested = false

    // Connection state
    private var peripheral: CBPeripheral?
    private var rxCharacteristic: CBCharacteristic?
    private var txCharacteristic: CBCharacteristic?
    private var connectContinuation: CheckedContinuation<Void, Error>?
    private var powerContinuation: CheckedContinuation<Void, Error>?
    private var writeContinuation: CheckedContinuation<Void, Error>?
    private var pairingAttempts = 0
    private let maxPairingAttempts = 3

    public override init() {
        // Deliberately do not touch `central` here: creating the manager is
        // what makes macOS ask for Bluetooth permission, and that should only
        // happen in response to a user action (scan/connect), not at launch.
        super.init()
    }

    // MARK: - MeshTransport

    public func startScan() async throws -> AsyncStream<[DiscoveredDevice]> {
        try await awaitPoweredOn()
        let (stream, continuation) = AsyncStream<[DiscoveredDevice]>.makeStream()
        scanContinuation = continuation
        scanRequested = true
        discovered.removeAll()
        central.scanForPeripherals(
            withServices: [MeshCoreBLE.serviceUUID],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
        log.info("scan started (service \(String(describing: MeshCoreBLE.serviceUUID), privacy: .public))")
        continuation.yield([])
        return stream
    }

    public func stopScan() {
        scanRequested = false
        central.stopScan()
        scanContinuation?.finish()
        scanContinuation = nil
    }

    public func connect(to device: DiscoveredDevice) async throws {
        disconnectRequestedByUser = false
        guard let target = knownPeripherals[device.id]
            ?? central.retrievePeripherals(withIdentifiers: [device.id]).first
        else {
            throw MeshTransportError.connectionFailed("Device is no longer known to Bluetooth; scan again.")
        }
        knownPeripherals[device.id] = target
        target.delegate = self
        peripheral = target
        pairingAttempts = 0
        rxCharacteristic = nil
        txCharacteristic = nil

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connectContinuation = continuation
            central.connect(target, options: nil)
        }
    }

    public func connectToKnownPeripheral(id: UUID) async throws {
        let target = knownPeripherals[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first
        guard let target else {
            throw MeshTransportError.connectionFailed("The remembered device is not known to Bluetooth. Scan to pair again.")
        }
        try await connect(to: DiscoveredDevice(id: id, name: target.name ?? "MeshCore", rssi: 0))
    }

    public func write(_ data: Data) async throws {
        guard let peripheral, let rxCharacteristic else {
            throw MeshTransportError.notConnected
        }
        let limit = peripheral.maximumWriteValueLength(for: .withResponse)
        guard data.count <= limit else {
            throw MeshTransportError.frameTooLarge(limit: limit, actual: data.count)
        }

        // A write that needs encryption gives macOS the chance to pair first;
        // insufficient-encryption failures are retried (each retry re-prompts).
        for _ in 0...maxPairingAttempts {
            do {
                try await writeOnce(data, peripheral: peripheral, characteristic: rxCharacteristic)
                return
            } catch MeshTransportError.insufficientEncryption {
                onPairingRequired?()
                continue
            }
        }
        throw MeshTransportError.insufficientEncryption
    }

    public func disconnect() {
        disconnectRequestedByUser = true
        guard let peripheral else { return }
        central.cancelPeripheralConnection(peripheral)
        cleanupConnectionState()
    }

    // MARK: - Helpers

    private func awaitPoweredOn() async throws {
        switch central.state {
        case .poweredOn:
            return
        case .unauthorized:
            throw MeshTransportError.bluetoothUnauthorized
        case .poweredOff, .unknown, .resetting, .unsupported:
            if central.state == .poweredOff || central.state == .unsupported {
                throw MeshTransportError.bluetoothUnavailable
            }
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                powerContinuation = continuation
            }
        @unknown default:
            throw MeshTransportError.bluetoothUnavailable
        }
    }

    private func writeOnce(_ data: Data, peripheral: CBPeripheral, characteristic: CBCharacteristic) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            writeContinuation = continuation
            peripheral.writeValue(data, for: characteristic, type: .withResponse)
        }
    }

    private func failConnect(_ error: Error) {
        guard let continuation = connectContinuation else { return }
        connectContinuation = nil
        if let peripheral {
            central.cancelPeripheralConnection(peripheral)
        }
        cleanupConnectionState()
        continuation.resume(throwing: error)
    }

    private func succeedConnect() {
        guard let continuation = connectContinuation else { return }
        connectContinuation = nil
        continuation.resume()
    }

    private func cleanupConnectionState() {
        peripheral = nil
        rxCharacteristic = nil
        txCharacteristic = nil
    }

    private func isInsufficientEncryption(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.code == CBATTError.insufficientEncryption.rawValue
            && nsError.domain.contains("CBATT")
    }

    private func mapError(_ error: Error) -> Error {
        if isInsufficientEncryption(error) {
            return MeshTransportError.insufficientEncryption
        }
        return MeshTransportError.connectionFailed(error.localizedDescription)
    }

    /// Retry an encrypted-access step (discovery/notify) after pairing prompt failures.
    private func retryAfterInsufficientEncryption(_ retry: () -> Void) -> Bool {
        guard pairingAttempts < maxPairingAttempts else { return false }
        pairingAttempts += 1
        log.info("encryption insufficient (attempt \(self.pairingAttempts)); retrying to re-prompt for pairing")
        onPairingRequired?()
        retry()
        return true
    }

    private func emitDiscovered() {
        let sorted = discovered.values.sorted { $0.rssi > $1.rssi }
        scanContinuation?.yield(sorted)
    }
}

// MARK: - CBCentralManagerDelegate

extension CoreBluetoothTransport: CBCentralManagerDelegate {
    public nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        // CBCentralManager callbacks arrive on .main, matching @MainActor isolation.
        MainActor.assumeIsolated {
            switch central.state {
            case .poweredOn:
                if let continuation = powerContinuation {
                    powerContinuation = nil
                    continuation.resume()
                }
                if scanRequested {
                    central.scanForPeripherals(
                        withServices: [MeshCoreBLE.serviceUUID],
                        options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
                    )
                }
            case .unauthorized:
                powerContinuation?.resume(throwing: MeshTransportError.bluetoothUnauthorized)
                powerContinuation = nil
            case .poweredOff, .unsupported:
                powerContinuation?.resume(throwing: MeshTransportError.bluetoothUnavailable)
                powerContinuation = nil
            default:
                break
            }
        }
    }

    public nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        MainActor.assumeIsolated {
            knownPeripherals[peripheral.identifier] = peripheral
            let name = peripheral.name
                ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
                ?? "MeshCore"
            discovered[peripheral.identifier] = DiscoveredDevice(
                id: peripheral.identifier,
                name: name,
                rssi: RSSI.intValue
            )
            emitDiscovered()
        }
    }

    public nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            log.info("connected to \(peripheral.name ?? "unknown", privacy: .public)")
            peripheral.discoverServices([MeshCoreBLE.serviceUUID])
        }
    }

    public nonisolated func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        MainActor.assumeIsolated {
            let message = error?.localizedDescription ?? "unknown error"
            failConnect(MeshTransportError.connectionFailed(message))
        }
    }

    public nonisolated func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        MainActor.assumeIsolated {
            let unexpected = !disconnectRequestedByUser
            cleanupConnectionState()
            if unexpected {
                onDisconnected?()
            }
            writeContinuation?.resume(throwing: MeshTransportError.notConnected)
            writeContinuation = nil
            let message = error.map { "The companion disconnected. (\(mapError($0).localizedDescription))" } ?? "disconnected"
            connectContinuation?.resume(throwing: MeshTransportError.connectionFailed(message))
            connectContinuation = nil
        }
    }
}

// MARK: - CBPeripheralDelegate

extension CoreBluetoothTransport: CBPeripheralDelegate {

    public nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            if let error {
                if isInsufficientEncryption(error),
                   retryAfterInsufficientEncryption({ peripheral.discoverServices([MeshCoreBLE.serviceUUID]) }) {
                    return
                }
                failConnect(mapError(error))
                return
            }
            guard let service = peripheral.services?.first(where: { $0.uuid == MeshCoreBLE.serviceUUID }) else {
                failConnect(MeshTransportError.connectionFailed("MeshCore service not found on this device. Is it running Companion Bluetooth firmware?"))
                return
            }
            peripheral.discoverCharacteristics(
                [MeshCoreBLE.rxCharacteristicUUID, MeshCoreBLE.txCharacteristicUUID],
                for: service
            )
        }
    }

    public nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        MainActor.assumeIsolated {
            if let error {
                if isInsufficientEncryption(error),
                   retryAfterInsufficientEncryption({
                       peripheral.discoverCharacteristics(
                           [MeshCoreBLE.rxCharacteristicUUID, MeshCoreBLE.txCharacteristicUUID],
                           for: service
                       )
                   }) {
                    return
                }
                failConnect(mapError(error))
                return
            }
            rxCharacteristic = service.characteristics?.first { $0.uuid == MeshCoreBLE.rxCharacteristicUUID }
            txCharacteristic = service.characteristics?.first { $0.uuid == MeshCoreBLE.txCharacteristicUUID }
            guard let txCharacteristic, rxCharacteristic != nil else {
                failConnect(MeshTransportError.connectionFailed("MeshCore UART characteristics missing on this device."))
                return
            }
            // Subscribing to TX requires the encrypted link — this is what
            // triggers macOS's pairing dialog on first connection.
            peripheral.setNotifyValue(true, for: txCharacteristic)
        }
    }

    public nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        MainActor.assumeIsolated {
            if let error {
                if isInsufficientEncryption(error),
                   retryAfterInsufficientEncryption({ peripheral.setNotifyValue(true, for: characteristic) }) {
                    return
                }
                failConnect(mapError(error))
                return
            }
            log.info("notifications enabled; ready for pairing-protected traffic")
            succeedConnect()
        }
    }

    public nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        MainActor.assumeIsolated {
            if let error {
                if isInsufficientEncryption(error) {
                    onPairingRequired?()
                    peripheral.setNotifyValue(true, for: characteristic)
                }
                return
            }
            guard let value = characteristic.value else { return }
            frameContinuation.yield(value)
        }
    }

    public nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didWriteValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        MainActor.assumeIsolated {
            guard let continuation = writeContinuation else { return }
            writeContinuation = nil
            if let error {
                continuation.resume(throwing: mapError(error))
            } else {
                continuation.resume()
            }
        }
    }
}
