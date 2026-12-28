import SwiftUI

/// Device details are populated by the connection handshake (issue #5).
struct DeviceView: View {
    var body: some View {
        ContentUnavailableView {
            Label("No Device", systemImage: "cpu")
        } description: {
            Text("Connect a companion radio to see its firmware, radio settings, and battery.")
        }
        .navigationTitle("Device")
    }
}
