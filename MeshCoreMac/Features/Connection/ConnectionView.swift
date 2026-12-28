import SwiftUI

/// Placeholder — replaced by the live scan/pair UI in the BLE milestone work.
struct ConnectionView: View {
    var body: some View {
        ContentUnavailableView {
            Label("No companion connected", systemImage: "dot.radiowaves.left.and.right")
        } description: {
            Text("Connect a MeshCore companion radio over Bluetooth to get started.")
        } actions: {
            Button("Scan for Devices…") {}
                .disabled(true)
        }
        .navigationTitle("Connection")
    }
}
