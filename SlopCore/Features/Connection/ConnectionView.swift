import SlopCoreKit
import SwiftUI

struct ConnectionView: View {
    @Environment(ConnectionViewModel.self) private var viewModel
    @Binding var selection: SidebarItem?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                statusHeader

                if viewModel.isConnected {
                    connectedSection
                } else {
                    scanSection
                }
            }
            .padding(24)
            .frame(maxWidth: 640, alignment: .leading)
        }
        .navigationTitle("Connection")
    }

    // MARK: - Sections

    private var statusHeader: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(statusColor)
                .frame(width: 10, height: 10)
            Text(viewModel.phase.label)
                .font(.headline)
            Spacer()
            if viewModel.isConnected {
                Text(viewModel.connectedDeviceName ?? "")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var statusColor: Color {
        switch viewModel.phase {
        case .connected: .green
        case .failed: .red
        case .idle: .secondary
        default: .orange
        }
    }

    @ViewBuilder
    private var scanSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            if case .failed(let message) = viewModel.phase {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }

            pairingHint

            HStack(spacing: 12) {
                if viewModel.phase == .scanning {
                    Button("Stop Scan", role: .cancel) { viewModel.stopScan() }
                } else {
                    Button {
                        viewModel.startScan()
                    } label: {
                        Label("Scan for Devices", systemImage: "magnifyingglass")
                    }
                    .disabled(viewModel.phase.isBusy)
                }

                if let last = viewModel.lastDeviceName, viewModel.phase == .idle {
                    Button {
                        Task { await viewModel.reconnectToLastDevice() }
                    } label: {
                        Label("Reconnect to \(last)", systemImage: "arrow.clockwise")
                    }
                }
            }

            if viewModel.devices.isEmpty {
                Text("MeshCore companion radios appear here as “MeshCore-…”. Make sure your radio is powered on and running Companion Bluetooth firmware, and that no other app is connected to it.")
                    .foregroundStyle(.secondary)
            } else {
                // Plain stacked rows: a List nested in this ScrollView picks up
                // its own content insets and renders indented/overlapping.
                VStack(spacing: 0) {
                    ForEach(Array(viewModel.devices.enumerated()), id: \.element.id) { index, device in
                        HStack(spacing: 12) {
                            Image(systemName: "dot.radiowaves.left.and.right")
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(device.name)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text("\(device.rssi) dBm")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            Spacer(minLength: 12)
                            Button("Connect") {
                                Task { await viewModel.connect(to: device) }
                            }
                            .disabled(viewModel.phase.isConnecting)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)

                        if index < viewModel.devices.count - 1 {
                            Divider()
                                .padding(.leading, 12)
                        }
                    }
                }
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    private var pairingHint: some View {
        if viewModel.phase == .connecting || viewModel.phase == .awaitingPairing {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "key.fill")
                Text("macOS will now ask you to pair. Enter the 6-digit PIN shown on your companion radio's screen (on a Wio Tracker L1 Pro, press its joystick to wake the display and read the PIN).")
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.yellow.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var connectedSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let session = viewModel.session {
                GroupBox("Companion") {
                    Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                        GridRow {
                            Text("Node name").foregroundStyle(.secondary)
                            Text(session.selfInfo.nodeName)
                        }
                        GridRow {
                            Text("Model").foregroundStyle(.secondary)
                            Text(session.deviceInfo.manufacturerModel)
                        }
                        GridRow {
                            Text("Firmware").foregroundStyle(.secondary)
                            Text("\(session.deviceInfo.firmwareVersion) (\(session.deviceInfo.firmwareBuildDate))")
                        }
                        if let battery = viewModel.battery {
                            GridRow {
                                Text("Battery").foregroundStyle(.secondary)
                                Text(String(format: "%.2f V", battery.batteryVolts))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if let notice = viewModel.notice {
                Label(notice, systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                Button("View Device Details") { selection = .device }
                Button("Disconnect", role: .destructive) { viewModel.disconnect() }
            }
        }
    }
}

#Preview {
    ConnectionPreviewHost()
}

#Preview("Scanning with devices") {
    ScanningPreviewHost()
}

#Preview("Connected") {
    ConnectedPreviewHost()
}

#Preview("Awaiting pairing") {
    PairingPreviewHost()
}
