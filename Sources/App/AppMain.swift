import SwiftUI

/// 应用入口
@main
struct AppMain: App {
    @State private var preferences = ImportPreferences()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(preferences)
        }
        .windowStyle(.titleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1100, height: 750)
        .windowToolbarStyle(.unifiedCompact)

        Settings {
            SettingsView()
                .environment(preferences)
        }
    }
}
