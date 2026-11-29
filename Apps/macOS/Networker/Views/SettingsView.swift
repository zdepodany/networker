import SwiftUI

/// Předvolby aplikace (Networker → Nastavení…, ⌘,).
struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("Obecné", systemImage: "gearshape") {
                GeneralSettingsView()
            }
        }
        .frame(width: 460)
    }
}

private struct GeneralSettingsView: View {
    @AppStorage(AppSettings.keepRunningInMenuBar) private var keepRunningInMenuBar = true
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var launchAtLoginError: String?

    var body: some View {
        Form {
            Section {
                Toggle("Po zavření okna běžet na pozadí", isOn: $keepRunningInMenuBar)
                Text(keepRunningInMenuBar
                    ? "Networker zůstane jen jako ikona v menu baru (bez ikony v Docku) a dál hlídá síť a posílá upozornění."
                    : "Zavřením hlavního okna se Networker ukončí, včetně ikony v menu baru.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Spouštět po přihlášení", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        guard enabled != LaunchAtLogin.isEnabled else { return }
                        do {
                            try LaunchAtLogin.set(enabled)
                            launchAtLoginError = nil
                        } catch {
                            launchAtLoginError = error.localizedDescription
                            launchAtLogin = LaunchAtLogin.isEnabled
                        }
                    }
                if let launchAtLoginError {
                    Text(launchAtLoginError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { launchAtLogin = LaunchAtLogin.isEnabled }
    }
}
