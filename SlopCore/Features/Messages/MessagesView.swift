import SwiftUI

/// Messaging arrives in milestone M2 (issues #9, #10).
struct MessagesView: View {
    var body: some View {
        ContentUnavailableView {
            Label("Messages", systemImage: "message")
        } description: {
            Text("Direct and channel messages will appear here once a companion is connected.")
        }
        .navigationTitle("Messages")
    }
}

#Preview {
    MessagesPreviewHost()
}
