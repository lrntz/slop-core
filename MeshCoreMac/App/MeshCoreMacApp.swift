import SwiftUI

@main
struct MeshCoreMacApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .defaultSize(width: 1080, height: 720)

        Settings {
            SettingsView()
        }
    }
}
