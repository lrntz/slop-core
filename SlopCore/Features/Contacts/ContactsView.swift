import SlopCoreKit
import SwiftUI

/// Live contact list synced from the companion radio (issue #8).
struct ContactsView: View {
    @Environment(ConnectionViewModel.self) private var connectionVM
    @State private var viewModel: ContactsViewModel?
    @Binding var selection: SidebarItem?

    var body: some View {
        Group {
            if connectionVM.isConnected {
                contentView
                    .task(id: connectionVM.session?.selfInfo.publicKeyHex) {
                        // Re-sync when the session changes (new connection).
                        let vm = ContactsViewModel(connectionVM: connectionVM, client: connectionVM.companionClient)
                        viewModel = vm
                        await vm.sync()
                    }
            } else {
                ContentUnavailableView {
                    Label("No Connection", systemImage: "person.2.slash")
                } description: {
                    Text("Connect a companion radio to sync its contact list.")
                } actions: {
                    Button("Go to Connection") { selection = .connection }
                }
            }
        }
        .navigationTitle("Contacts")
        .toolbar {
            if connectionVM.isConnected {
                ToolbarItem {
                    Button {
                        Task { await viewModel?.forceFullSync() }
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
                if viewModel.isLoading && viewModel.contacts.isEmpty {
                    ProgressView("Loading contacts…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error = viewModel.lastError, viewModel.contacts.isEmpty {
                    ContentUnavailableView {
                        Label("Sync Failed", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(error)
                    }
                } else if viewModel.contacts.isEmpty {
                    ContentUnavailableView {
                        Label("No Contacts", systemImage: "person.2")
                    } description: {
                        Text("This radio has no stored contacts yet. Contacts appear here automatically as your node discovers other MeshCore devices on the mesh.")
                    }
                } else {
                    List(viewModel.contacts) { contact in
                        ContactRow(
                            contact: contact,
                            onRemove: { Task { await viewModel.remove(contact) } },
                            onResetPath: { Task { await viewModel.resetPath(to: contact) } }
                        )
                    }
                    .listStyle(.inset)
                }

                if let error = viewModel.lastError, !viewModel.contacts.isEmpty {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                HStack {
                    Text("\(viewModel.contacts.count) of \(viewModel.totalCount) contacts")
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
}

private struct ContactRow: View {
    let contact: Contact
    let onRemove: () async -> Void
    let onResetPath: () async -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: iconForType)
                .foregroundStyle(.secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(contact.displayName)
                        .fontWeight(.medium)
                    if contact.advertType == .repeater {
                        Text("REPEATER")
                            .font(.caption2)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.blue.opacity(0.15), in: Capsule())
                            .foregroundStyle(.blue)
                    }
                }
                Text(contact.publicKeyPrefixHex)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                if let lastAdvert = contact.lastAdvertDate {
                    Text("Last heard \(lastAdvert.formatted(.relative(presentation: .named)))")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                if let hops = contact.hopCount {
                    Text("\(hops) hop\(hops == 1 ? "" : "s") away")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer()

            Menu {
                Button {
                    Task { await onResetPath() }
                } label: {
                    Label("Reset Path", systemImage: "arrow.trianglehead.2.clockwise")
                }
                Divider()
                Button(role: .destructive) {
                    Task { await onRemove() }
                } label: {
                    Label("Remove Contact", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .frame(width: 24)
        }
        .padding(.vertical, 6)
    }

    private var iconForType: String {
        switch contact.advertType {
        case .repeater?: "dot.radiowaves.left.and.right"
        case .roomServer?: "building.2"
        case .sensor?: "sensor"
        case .chat?: "person"
        case .none?, nil: "person"
        }
    }
}

#Preview {
    ContactsPreviewHost()
}
