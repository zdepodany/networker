import NetworkerCore
import SwiftData
import SwiftUI

@main
struct NetworkerApp: App {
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

        MenuBarExtra {
            MenuBarView()
                .environment(model)
                .modelContainer(model.container)
                .task { model.start() }
        } label: {
            Image(systemName: model.monitor.status.menuBarSymbol)
        }
        .menuBarExtraStyle(.window)
    }
}
