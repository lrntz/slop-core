import SwiftUI

@main
struct MeshCoreMacApp: App {
    @State private var connectionViewModel = ConnectionViewModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(connectionViewModel)
        }
        .defaultSize(width: 1080, height: 720)

        Settings {
            SettingsView()
                .environment(connectionViewModel)
        }
    }
}
