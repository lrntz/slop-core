import SwiftUI

/// Placeholder until the real Settings window lands (issue #16).
struct SettingsView: View {
    var body: some View {
        Form {
            Section("General") {
                LabeledContent("Version", value: "0.1.0 (development)")
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
    }
}
