import SwiftUI

struct SettingsView: View {
    @Environment(ConnectionViewModel.self) private var viewModel

    var body: some View {
        Form {
            Section("General") {
                LabeledContent("Version", value: "0.1.0 (development)")
            }

            Section("Bluetooth Companion") {
                if let last = viewModel.lastDeviceName {
                    LabeledContent("Last device", value: last)
                    Button("Forget Last Device", role: .destructive) {
                        viewModel.forgetLastDevice()
                    }
                } else {
                    Text("No companion remembered yet.")
                        .foregroundStyle(.secondary)
                }
                Text("Pairing happens through the standard macOS Bluetooth dialog: when prompted, enter the PIN shown on your companion radio's screen.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
    }
}

#Preview {
    SettingsPreviewHost()
}
