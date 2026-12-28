import SwiftUI

/// Advert/repeater discovery arrives in milestone M3 (issue #12).
struct DiscoveryView: View {
    var body: some View {
        ContentUnavailableView {
            Label("Repeaters & Discovery", systemImage: "point.3.connected.trianglepath.dotted")
        } description: {
            Text("Heard adverts, repeaters, and path information will appear here.")
        }
        .navigationTitle("Repeaters & Discovery")
    }
}

#Preview {
    DiscoveryPreviewHost()
}
