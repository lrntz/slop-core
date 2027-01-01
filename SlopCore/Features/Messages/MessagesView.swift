import SlopCoreKit
import SwiftUI

/// Unified message view: direct messages + channel messages (issues #9, #10).
struct MessagesView: View {
    @Environment(ConnectionViewModel.self) private var connectionVM
    @State private var viewModel: MessagesViewModel?
    @Binding var selection: SidebarItem?

    var body: some View {
        Group {
            if connectionVM.isConnected {
                contentView
                    .task(id: connectionVM.session?.selfInfo.publicKeyHex) {
                        let vm = MessagesViewModel(connectionVM: connectionVM)
                        viewModel = vm
                        await vm.drainMessages()
                    }
            } else {
                ContentUnavailableView {
                    Label("No Connection", systemImage: "message")
                } description: {
                    Text("Connect a companion radio to see messages.")
                } actions: {
                    Button("Go to Connection") { selection = .connection }
                }
            }
        }
        .navigationTitle("Messages")
        .toolbar {
            if connectionVM.isConnected {
                ToolbarItem {
                    Button {
                        Task { await viewModel?.drainMessages() }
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
                if isLoadingAndEmpty(viewModel) {
                    ProgressView("Loading messages…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error = viewModel.lastError, isEmpty(viewModel) {
                    ContentUnavailableView {
                        Label("Sync Failed", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(error)
                    }
                } else if isEmpty(viewModel) {
                    ContentUnavailableView {
                        Label("No Messages", systemImage: "message")
                    } description: {
                        Text("Direct and channel messages will appear here as they arrive on the mesh.")
                    }
                } else {
                    // Combined list: direct messages then channel messages.
                    List {
                        Section("Direct Messages (\(viewModel.directMessages.count))") {
                            ForEach(viewModel.directMessages, id: \.timestamp) { msg in
                                MessageRow(message: .contact(msg))
                            }
                        }
                        Section("Channel Messages (\(viewModel.channelMessages.count))") {
                            ForEach(viewModel.channelMessages, id: \.timestamp) { msg in
                                MessageRow(message: .channel(msg))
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
            }
        } else {
            ProgressView()
        }
    }

    private func isLoadingAndEmpty(_ vm: MessagesViewModel) -> Bool {
        vm.isLoading && vm.directMessages.isEmpty && vm.channelMessages.isEmpty
    }

    private func isEmpty(_ vm: MessagesViewModel) -> Bool {
        vm.directMessages.isEmpty && vm.channelMessages.isEmpty
    }
}

private enum DisplayMessage {
    case contact(ContactMessage)
    case channel(ChannelMessage)
}

private struct MessageRow: View {
    let message: DisplayMessage

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: iconForType)
                .foregroundStyle(.secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title)
                        .fontWeight(.medium)
                    Spacer()
                    Text(timestamp.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(text)
                    .font(.body)
                if let route = routeDescription {
                    Text(route)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 6)
    }

    private var title: String {
        switch message {
        case .contact(let msg):
            return "From \(msg.publicKeyPrefix.hexString)"
        case .channel(let msg):
            return "Channel \(msg.channelIndex)"
        }
    }

    private var text: String {
        switch message {
        case .contact(let msg): msg.text
        case .channel(let msg): msg.text
        }
    }

    private var timestamp: Date {
        switch message {
        case .contact(let msg): msg.timestamp
        case .channel(let msg): msg.timestamp
        }
    }

    private var iconForType: String {
        switch message {
        case .contact: "person.crop.circle"
        case .channel: "number.square"
        }
    }

    private var routeDescription: String? {
        switch message {
        case .contact(let msg):
            return msg.route.hopCount.map { "Flooded (\($0) hops)" } ?? "Direct"
        case .channel(let msg):
            return msg.route.hopCount.map { "Flooded (\($0) hops)" } ?? "Direct"
        }
    }
}

extension Data {
    var hexString: String {
        map { String(format: "%02X", $0) }.joined()
    }
}

#Preview {
    MessagesPreviewHost()
}
