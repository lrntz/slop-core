import SlopCoreKit
import SwiftUI

/// Repeaters, room servers, and discovered mesh nodes (issue #12).
struct DiscoveryView: View {
    @Environment(ConnectionViewModel.self) private var connectionVM
    @State private var viewModel: DiscoveryViewModel?
    @Binding var selection: SidebarItem?

    var body: some View {
        Group {
            if connectionVM.isConnected {
                contentView
                    .task(id: connectionVM.session?.selfInfo.publicKeyHex) {
                        let vm = DiscoveryViewModel(connectionVM: connectionVM)
                        viewModel = vm
                        await vm.refresh()
                    }
            } else {
                ContentUnavailableView {
                    Label("No Connection", systemImage: "point.3.connected.trianglepath.dotted")
                } description: {
                    Text("Connect a companion radio to discover mesh nodes.")
                } actions: {
                    Button("Go to Connection") { selection = .connection }
                }
            }
        }
        .navigationTitle("Repeaters & Discovery")
        .toolbar {
            if connectionVM.isConnected {
                ToolbarItem {
                    Button {
                        Task { await viewModel?.refresh() }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .disabled(viewModel?.isLoading ?? false)
                }
            }
        }
    }

    @ViewBuilder
    private var contentView: some View {
        if let viewModel {
            VStack(spacing: 0) {
                if viewModel.isLoading && viewModel.repeaters.isEmpty && viewModel.roomServers.isEmpty {
                    ProgressView("Discovering nodes…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error = viewModel.lastError, isEmpty(viewModel) {
                    ContentUnavailableView {
                        Label("Discovery Failed", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(error)
                    }
                } else if isEmpty(viewModel) {
                    ContentUnavailableView {
                        Label("No Nodes Found", systemImage: "point.3.connected.trianglepath.dotted")
                    } description: {
                        Text("Repeaters, room servers, and other MeshCore nodes will appear here as they advertise on the mesh.")
                    }
                } else {
                    List {
                        if !viewModel.repeaters.isEmpty {
                            Section("Repeaters (\(viewModel.repeaters.count))") {
                                ForEach(viewModel.repeaters) { contact in
                                    NodeRow(contact: contact)
                                }
                            }
                        }
                        if !viewModel.roomServers.isEmpty {
                            Section("Room Servers (\(viewModel.roomServers.count))") {
                                ForEach(viewModel.roomServers) { contact in
                                    NodeRow(contact: contact)
                                }
                            }
                        }
                        if !viewModel.otherNodes.isEmpty {
                            Section("Other Nodes (\(viewModel.otherNodes.count))") {
                                ForEach(viewModel.otherNodes) { contact in
                                    NodeRow(contact: contact)
                                }
                            }
                        }
                    }
                    .listStyle(.inset)
                }

                if let error = viewModel.lastError, !isEmpty(viewModel) {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                HStack {
                    Text("\(totalNodeCount(viewModel)) node\(totalNodeCount(viewModel) == 1 ? "" : "s") discovered")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if viewModel.isLoading {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                .padding(12)
            }
        } else {
            ProgressView()
        }
    }

    private func isEmpty(_ vm: DiscoveryViewModel) -> Bool {
        vm.repeaters.isEmpty && vm.roomServers.isEmpty && vm.otherNodes.isEmpty
    }

    private func totalNodeCount(_ vm: DiscoveryViewModel) -> Int {
        vm.repeaters.count + vm.roomServers.count + vm.otherNodes.count
    }
}

private struct NodeRow: View {
    let contact: Contact

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: iconForType)
                .foregroundStyle(.secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 3) {
                Text(contact.displayName)
                    .fontWeight(.medium)
                Text(contact.publicKeyPrefixHex)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    if let hops = contact.hopCount {
                        Text("\(hops) hop\(hops == 1 ? "" : "s")")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    if let lastAdvert = contact.lastAdvertDate {
                        Text("Last seen \(lastAdvert.formatted(.relative(presentation: .named)))")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    if contact.hasLocation {
                        Text(String(format: "%.4f°, %.4f°", contact.latitude, contact.longitude))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            Spacer()
        }
        .padding(.vertical, 6)
    }

    private var iconForType: String {
        switch contact.advertType {
        case .repeater?: "dot.radiowaves.left.and.right"
        case .roomServer?: "building.2"
        case .sensor?: "sensor"
        case .chat?: "person.crop.circle"
        case .none?, nil: "person.crop.circle"
        }
    }
}

#Preview {
    DiscoveryPreviewHost()
}
