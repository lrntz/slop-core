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
                ConnectionView()
            case .messages:
                MessagesView()
            case .contacts:
                ContactsView()
            case .discovery:
                DiscoveryView()
            case .device:
                DeviceView()
            }
        }
        .frame(minWidth: 900, minHeight: 560)
    }
}
