import SwiftUI

/// Sidebar sections. Raw values double as titles.
enum SidebarItem: String, CaseIterable, Identifiable {
    case connection = "Connection"
    case messages = "Messages"
    case contacts = "Contacts"
    case discovery = "Repeaters & Discovery"
    case device = "Device"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .connection: "dot.radiowaves.left.and.right"
        case .messages: "message"
        case .contacts: "person.2"
        case .discovery: "tower.broadcast"
        case .device: "cpu"
        }
    }
}

struct RootView: View {
    @Environment(ConnectionViewModel.self) private var viewModel
    @State private var selection: SidebarItem? = .connection

    var body: some View {
        NavigationSplitView {
            List(SidebarItem.allCases, selection: $selection) { item in
                Label(item.rawValue, systemImage: item.systemImage)
                    .tag(item)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 280)
        } detail: {
            switch selection ?? .connection {
            case .connection:
                ConnectionView(selection: $selection)
            case .messages:
                MessagesView()
            case .contacts:
                ContactsView()
            case .discovery:
                DiscoveryView()
            case .device:
                DeviceView(selection: $selection)
            }
        }
        .frame(minWidth: 900, minHeight: 560)
        .toolbar {
            ToolbarItem(placement: .automatic) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(viewModel.isConnected ? Color.green : Color.secondary)
                        .frame(width: 8, height: 8)
                    Text(viewModel.connectedDeviceName ?? viewModel.phase.label)
                        .foregroundStyle(.secondary)
                }
                .help(viewModel.phase.label)
            }

            ToolbarItem(placement: .automatic) {
                if viewModel.isConnected {
                    Button("Disconnect", role: .destructive) {
                        viewModel.disconnect()
                    }
                } else if viewModel.phase == .scanning {
                    Button("Stop Scan") { viewModel.stopScan() }
                } else {
                    Button {
                        selection = .connection
                        viewModel.startScan()
                    } label: {
                        Label("Connect…", systemImage: "dot.radiowaves.left.and.right")
                    }
                    .disabled(viewModel.phase.isBusy)
                }
            }
        }
    }
}
