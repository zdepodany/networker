import NetworkerCore
import SwiftUI

struct DeviceListView: View {
    let devices: [Device]
    @Binding var selection: Device.ID?
    /// Hledaný text – pole je v toolbaru `ContentView` (viz `SidebarSection.searchPrompt`).
    var search: String = ""

    enum Filter: String, CaseIterable, Identifiable {
        case all = "Vše"
        case online = "Online"
        case offline = "Offline"
        case unknown = "Nepotvrzená"
        var id: String { rawValue }
    }

    @State private var filter: Filter = .all
    @State private var sortOrder: [KeyPathComparator<Device>] = [KeyPathComparator(\Device.ipSortKey)]

    private var rows: [Device] {
        devices
            .filter { device in
                switch filter {
                case .all: true
                case .online: device.isOnline
                case .offline: !device.isOnline
                case .unknown: !device.isKnown
                }
            }
            .filter { device in
                guard !search.isEmpty else { return true }
                return [device.displayName, device.ipAddress, device.macAddress ?? "", device.vendor ?? "", device.hostname ?? "", device.kind.label]
                    .contains { $0.localizedCaseInsensitiveContains(search) }
            }
            .sorted(using: sortOrder)
    }

    var body: some View {
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Zařízení", value: \Device.displayName) { device in
                HStack(spacing: 10) {
                    DeviceIcon(kind: device.kind, isOnline: device.isOnline, size: 28, isThread: device.isThread, isAsleep: device.isAsleep)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(device.displayName).fontWeight(.medium)
                            if !device.isKnown { Chip(text: "nové", tint: .orange) }
                        }
                        if !device.subtitle.isEmpty {
                            Text(device.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .padding(.vertical, 3)
                .opacity(device.isOnline ? 1 : 0.6)
            }
            .width(min: 220, ideal: 280)

            TableColumn("Stav", value: \Device.lastSeen) { device in
                HStack(spacing: 6) {
                    StatusDot(isOnline: device.isOnline, isAsleep: device.isAsleep)
                    Text(device.isOnline ? (device.isAsleep ? "Klidový režim" : "Online") : device.lastSeen.formatted(.relative(presentation: .named)))
                        .foregroundStyle(device.isOnline ? .primary : .secondary)
                }
            }
            .width(min: 90, ideal: 120)

            TableColumn("IP adresa", value: \Device.ipSortKey) { device in
                Text(device.ipAddress).monospacedDigit().textSelection(.enabled)
            }
            .width(min: 100, ideal: 115)

            TableColumn("MAC adresa") { device in
                Text(device.macAddress ?? "–")
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(device.hasPrivateMAC ? .secondary : .primary)
                    .help(device.hasPrivateMAC ? "Soukromá (náhodná) MAC adresa" : "")
            }
            .width(min: 130, ideal: 150)

            TableColumn("Typ", value: \Device.kindRaw) { device in
                Text(device.kind.label).foregroundStyle(.secondary)
            }
            .width(min: 80, ideal: 110)

            TableColumn("Latence") { device in
                Text(device.isOnline ? (device.lastLatencyMs?.latencyText ?? "–") : "–")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .width(min: 60, ideal: 70)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                Picker("Filtr", selection: $filter) {
                    ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                Text("\(rows.count) z \(devices.count)")
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }
}
