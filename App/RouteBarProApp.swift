import SwiftUI

@main
struct RouteBarProApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("RouteBar Pro", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 1040, minHeight: 680)
        }
        .defaultSize(width: 1180, height: 760)

        MenuBarExtra {
            MenuBarView()
                .environmentObject(model)
        } label: {
            Image(systemName: "network")
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView()
                .environmentObject(model)
                .frame(minWidth: 560, minHeight: 460)
        }
    }
}
