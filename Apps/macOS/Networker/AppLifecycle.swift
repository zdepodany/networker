import AppKit
import ServiceManagement

/// Klíče předvoleb aplikace (UserDefaults / @AppStorage).
enum AppSettings {
    /// Po zavření hlavního okna nechat appku běžet jen s ikonou v menu baru (bez ikony v Docku).
    static let keepRunningInMenuBar = "settings.keepRunningInMenuBar"

    static var isKeepRunningInMenuBar: Bool {
        UserDefaults.standard.object(forKey: keepRunningInMenuBar) as? Bool ?? true
    }
}

/// Spouštění po přihlášení přes `SMAppService`.
enum LaunchAtLogin {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func set(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

/// Hlídá hlavní okno: dokud je otevřené, má appka ikonu v Docku; po zavření buď
/// běží dál jen v menu baru, nebo se ukončí (podle předvoleb).
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var observers: [NSObjectProtocol] = []
    /// Spuštěno jako položka po přihlášení → hlavní okno neotevírat, jen menu bar.
    private var launchedAtLogin = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        launchedAtLogin = event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if launchedAtLogin {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if launchedAtLogin {
            // SwiftUI otevírá okno WindowGroup při startu – hned ho zavřeme (i to obnovené).
            closeMainWindows()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.closeMainWindows()
                self?.launchedAtLogin = false
            }
        }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated { [weak self] in
                guard let window, Self.isMainWindow(window) else { return }
                if self?.launchedAtLogin == true {
                    window.close()
                    return
                }
                Self.showInDock()
            }
        })
        observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let window, Self.isMainWindow(window) else { return }
                // Okno je v tuto chvíli ještě v seznamu – vyhodnotit až po zavření.
                DispatchQueue.main.async { Self.mainWindowClosed() }
            }
        })
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Řešíme sami podle hlavního okna – panel menu baru ani Nastavení se nepočítají.
        false
    }

    /// Klik na ikonu v Docku bez otevřeného okna → otevřít hlavní okno (SwiftUI ho vytvoří).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        true
    }

    /// Okno z `WindowGroup(id: "main")` má identifier ve tvaru `main-AppWindow-1`.
    static func isMainWindow(_ window: NSWindow) -> Bool {
        window.identifier?.rawValue.hasPrefix("main") == true
    }

    static func showInDock() {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
    }

    private func closeMainWindows() {
        for window in NSApp.windows where Self.isMainWindow(window) {
            window.close()
        }
        NSApp.setActivationPolicy(.accessory)
    }

    private static func mainWindowClosed() {
        let hasMainWindow = NSApp.windows.contains { isMainWindow($0) && $0.isVisible }
        guard !hasMainWindow else { return }
        if AppSettings.isKeepRunningInMenuBar || NSApp.activationPolicy() == .accessory {
            NSApp.setActivationPolicy(.accessory)
        } else {
            NSApp.terminate(nil)
        }
    }
}
