import NetworkerCore
import SwiftData
import SwiftUI

@main
struct NetworkerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup("Networker", id: "main") {
            ContentView()
                .environment(model)
                .task { model.start() }
                .frame(minWidth: 920, minHeight: 600)
        }
        .modelContainer(model.container)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Skenovat síť") {
                    Task { await model.scan() }
                }
                .keyboardShortcut("r")
                .disabled(model.isScanning)
            }
        }

        Settings {
            SettingsView()
        }

        MenuBarExtra {
            MenuBarView()
                .environment(model)
                .modelContainer(model.container)
                .task { model.start() }
        } label: {
            Image(systemName: model.monitor.status.menuBarSymbol)
                // Ikona v menu baru existuje vždy – i když se po přihlášení neotevře hlavní okno.
                .task { model.start() }
        }
        .menuBarExtraStyle(.window)
    }
}
