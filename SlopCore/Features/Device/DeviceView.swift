import AppKit
import SlopCoreKit
import SwiftUI

struct DeviceView: View {
    @Environment(ConnectionViewModel.self) private var viewModel
    @Binding var selection: SidebarItem?

    var body: some View {
        Group {
            if let session = viewModel.session {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        deviceSection(session.deviceInfo)
                        nodeSection(session.selfInfo)
                        radioSection(session.selfInfo)
                        batterySection
                    }
                    .padding(24)
                    .frame(maxWidth: 640, alignment: .leading)
                }
            } else {
                ContentUnavailableView {
                    Label("No Device", systemImage: "cpu")
                } description: {
                    Text("Connect a companion radio to see its firmware, radio settings, and battery.")
                } actions: {
                    Button("Go to Connection") { selection = .connection }
                }
            }
        }
        .navigationTitle("Device")
    }

    private func deviceSection(_ info: DeviceInfo) -> some View {
        GroupBox("Device") {
            rows {
                row("Model", info.manufacturerModel)
                row("Firmware version", info.firmwareVersion)
                row("Firmware build", info.firmwareBuildDate)
                row("Protocol version", "\(info.firmwareVersionCode)")
                if let maxContacts = info.maxContacts {
                    row("Max contacts", "\(maxContacts)")
                }
                if let maxChannels = info.maxChannels {
                    row("Channel slots", "\(maxChannels)")
                }
            }
        }
    }

    private func nodeSection(_ info: SelfInfo) -> some View {
        GroupBox("Node") {
            rows {
                row("Name", info.nodeName)
                HStack {
                    Text("Public key").foregroundStyle(.secondary)
                    Spacer()
                    Text(abbreviatedKey(info.publicKeyHex))
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(info.publicKeyHex, forType: .string)
                    }
                    .buttonStyle(.borderless)
                    .padding(.leading, 6)
                }
                row("Advert type", info.isChatNode ? "Chat node" : "\(info.advertType)")
                if info.latitude != 0 || info.longitude != 0 {
                    row("Advertised location", "\(info.latitude), \(info.longitude)")
                }
            }
        }
    }

    private func radioSection(_ info: SelfInfo) -> some View {
        GroupBox("Radio") {
            rows {
                row("Frequency", String(format: "%.3f MHz", info.radioFrequencyMHz))
                row("Bandwidth", String(format: "%.1f kHz", info.radioBandwidthKHz))
                row("Spreading factor", "SF\(info.spreadingFactor)")
                row("Coding rate", "CR\(info.codingRate)")
                row("TX power", "\(info.txPowerDBm) dBm (max \(info.maxTXPowerDBm) dBm)")
            }
        }
    }

    private var batterySection: some View {
        GroupBox("Battery & Storage") {
            VStack(alignment: .leading, spacing: 8) {
                if let battery = viewModel.battery {
                    rows {
                        row("Battery", String(format: "%.2f V (%d mV)", battery.batteryVolts, battery.batteryMillivolts))
                        row("Storage used", "\(battery.usedStorageKB) KB")
                        row("Storage total", "\(battery.totalStorageKB) KB")
                    }
                } else {
                    Text("Not read yet.").foregroundStyle(.secondary)
                }
                Button("Refresh") {
                    Task { await viewModel.refreshBattery() }
                }
                .disabled(!viewModel.isConnected)
            }
        }
    }

    // MARK: - Helpers

    @ViewBuilder
    private func rows(@ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value)
        }
    }

    private func abbreviatedKey(_ hex: String) -> String {
        guard hex.count > 16 else { return hex }
        let head = hex.prefix(8)
        let tail = hex.suffix(8)
        return "\(head)…\(tail)"
    }
}

#Preview {
    DevicePreviewHost()
}

#Preview("Connected device") {
    ConnectedDevicePreviewHost()
}
