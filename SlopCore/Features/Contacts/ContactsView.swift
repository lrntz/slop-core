import SwiftUI

/// Contacts arrive in milestone M2 (issue #8).
struct ContactsView: View {
    var body: some View {
        ContentUnavailableView {
            Label("Contacts", systemImage: "person.2")
        } description: {
            Text("Contacts synced from your companion radio will appear here.")
        }
        .navigationTitle("Contacts")
    }
}

#Preview {
    ContactsPreviewHost()
}
