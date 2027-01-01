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
        case .discovery: "point.3.connected.trianglepath.dotted"
        case .device: "cpu"
        }
    }
}

struct RootView: View {
    @Environment(ConnectionViewModel.self) private var viewModel
    @State private var selection: SidebarItem? = .connection

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                List(SidebarItem.allCases, selection: $selection) { item in
                    Label(item.rawValue, systemImage: item.systemImage)
                        .tag(item)
                }
                connectionStatusBar
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 280)
        } detail: {
            switch selection ?? .connection {
            case .connection:
                ConnectionView(selection: $selection)
            case .messages:
                MessagesView(selection: $selection)
            case .contacts:
                ContactsView(selection: $selection)
            case .discovery:
                DiscoveryView(selection: $selection)
            case .device:
                DeviceView(selection: $selection)
            }
        }
        .frame(minWidth: 900, minHeight: 560)
        .toolbar {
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
                            .labelStyle(.titleAndIcon)
                    }
                    .disabled(viewModel.phase.isBusy)
                }
            }
        }
    }

    /// Connection status pinned under the sidebar (keeps the toolbar to a single action button).
    private var connectionStatusBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
            Text(viewModel.connectedDeviceName ?? viewModel.phase.label)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            if viewModel.phase.isBusy {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
        .overlay(alignment: .top) { Divider() }
        .help(viewModel.phase.label)
    }

    private var statusColor: Color {
        switch viewModel.phase {
        case .connected: .green
        case .failed: .red
        case .idle: .secondary
        default: .orange
        }
    }
}

#Preview {
    RootPreviewHost()
}
