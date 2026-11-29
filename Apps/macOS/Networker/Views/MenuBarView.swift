import NetworkerCore
import SwiftData
import SwiftUI

/// Rychlý přehled v menu baru.
struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Query private var allDevices: [Device]

    private var devices: [Device] {
        guard let key = model.networkKey else { return allDevices }
        return allDevices.filter { $0.networkKey == key }
    }

    var body: some View {
        let status = model.monitor.status
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: status.symbol)
                    .font(.title2)
                    .foregroundStyle(status.color)
                VStack(alignment: .leading, spacing: 1) {
                    Text(status.label).font(.headline)
                    if let ip = model.monitor.publicIP {
                        Text(ip).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }

            HStack(spacing: 10) {
                MiniStat(title: "Internet", value: model.monitor.latest(.cloudflare)?.milliseconds?.latencyText ?? "–")
                MiniStat(title: "Router", value: model.monitor.latest(.gateway)?.milliseconds?.latencyText ?? "–")
                MiniStat(title: "Zařízení", value: "\(devices.filter(\.isOnline).count)")
            }

            let unknown = devices.filter { !$0.isKnown && $0.isOnline }
            if !unknown.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Nová zařízení").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                    ForEach(unknown.prefix(4)) { device in
                        HStack(spacing: 8) {
                            DeviceIcon(kind: device.kind, size: 20, isThread: device.isThread)
                            Text(device.displayName).font(.callout).lineLimit(1)
                            Spacer()
                            Text(device.ipAddress).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
            }

            Divider()

            HStack {
                Button {
                    AppDelegate.showInDock()
                    openWindow(id: "main")
                    NSApp.activate()
                } label: {
                    Label("Otevřít Networker", systemImage: "macwindow")
                }
                Spacer()
                Button {
                    Task { await model.scan() }
                } label: {
                    if model.isScanning {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(model.isScanning)
                .help("Skenovat síť")
                SettingsLink {
                    Image(systemName: "gearshape")
                }
                .simultaneousGesture(TapGesture().onEnded {
                    AppDelegate.showInDock()
                    NSApp.activate()
                })
                .help("Nastavení")
                Button {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "power")
                }
                .help("Ukončit")
            }
            .buttonStyle(.borderless)
        }
        .padding(16)
        .frame(width: 320)
    }
}

private struct MiniStat: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
