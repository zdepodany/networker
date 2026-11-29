import Charts
import NetworkerCore
import SwiftUI

/// Přehled Wi-Fi sítí, které Mac zachytí ve svém okolí. Dokud je otevřený, skenuje se živě.
struct NearbyNetworksView: View {
    @Environment(AppModel.self) private var model
    /// Zařízení aktuální sítě – kvůli spárování AP se zařízením.
    let devices: [Device]
    /// Hledaný text – pole je v toolbaru `ContentView` (viz `SidebarSection.searchPrompt`).
    var search: String = ""
    var onSelectDevice: (Device.ID) -> Void

    enum BandFilter: Hashable, CaseIterable, Identifiable {
        case all, ghz2, ghz5, ghz6
        var id: Self { self }

        var title: String {
            switch self {
            case .all: "Vše"
            case .ghz2: "2,4 GHz"
            case .ghz5: "5 GHz"
            case .ghz6: "6 GHz"
            }
        }

        var band: WiFiBand? {
            switch self {
            case .all: nil
            case .ghz2: .ghz2
            case .ghz5: .ghz5
            case .ghz6: .ghz6
            }
        }
    }

    @State private var bandFilter: BandFilter = .all
    @State private var expanded: Set<String> = []

    private var allNetworks: [WiFiNetwork] {
        var networks = model.nearbyWiFi
        if let connection = model.wifiConnection { networks.append(connection) }
        return networks
    }

    private var groups: [WiFiNetworkGroup] {
        let filtered = allNetworks.filter { network in
            if let band = bandFilter.band, network.band != band { return false }
            guard !search.isEmpty else { return true }
            return [network.ssid ?? "Skrytá síť", network.bssid.description, network.vendor ?? "", device(for: network)?.displayName ?? ""]
                .contains { $0.localizedCaseInsensitiveContains(search) }
        }
        return WiFiNetworkGroup.group(filtered, pinned: model.wifiConnection?.bssid)
    }

    var body: some View {
        Group {
            switch model.location.access {
            case .granted:
                if allNetworks.isEmpty {
                    emptyState
                } else {
                    table
                }
            case .notDetermined, .denied:
                LocationRequiredView()
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .task(id: "\(model.location.access)-\(model.liveWiFiInterval.rawValue)") {
            guard model.location.access == .granted else { return }
            await model.runLiveWiFiScan()
        }
    }

    // MARK: - Tabulka

    private var table: some View {
        let groups = groups
        return Table(of: NearbyRow.self) {
            TableColumn("Síť") { row in
                NetworkNameCell(row: row, connectedBSSID: model.wifiConnection?.bssid)
            }
            .width(min: 200, ideal: 250)

            TableColumn("Signál") { row in
                HStack(spacing: 8) {
                    SignalMeter(rssi: row.network.rssi)
                    Text("\(row.network.rssi) dBm")
                        .monospacedDigit()
                        .foregroundStyle(row.isChild ? .secondary : .primary)
                }
                .help(signalHelp(row.network))
            }
            .width(min: 175, ideal: 185)

            TableColumn("Průběh") { row in
                SignalSparkline(samples: samples(for: row), color: row.network.quality.color)
                    .help("Signál za posledních 10 minut")
            }
            .width(min: 70, ideal: 100)

            TableColumn("Kanál") { row in
                Text(channelText(row)).foregroundStyle(.secondary).lineLimit(1)
            }
            .width(min: 90, ideal: 150)

            TableColumn("Zabezpečení") { row in
                SecurityLabel(security: row.group?.weakestSecurity ?? row.network.security)
            }
            .width(min: 90, ideal: 120)

            TableColumn("Standard") { row in
                let standard = row.group?.bestStandard ?? row.network.standard
                Text(standard?.label ?? "–")
                    .foregroundStyle(.secondary)
                    .help(standard?.ieee ?? "")
            }
            .width(min: 60, ideal: 75)

            TableColumn("Access point") { row in
                accessPointCell(row)
            }
            .width(min: 120, ideal: 170)
        } rows: {
            ForEach(groups) { group in
                if group.accessPoints.count > 1 {
                    DisclosureTableRow(NearbyRow(group: group), isExpanded: expansion(for: group)) {
                        ForEach(group.accessPoints) { ap in
                            TableRow(NearbyRow(accessPoint: ap))
                        }
                    }
                } else {
                    TableRow(NearbyRow(single: group))
                }
            }
        }
    }

    private func expansion(for group: WiFiNetworkGroup) -> Binding<Bool> {
        Binding(
            get: { expanded.contains(group.id) },
            set: { if $0 { expanded.insert(group.id) } else { expanded.remove(group.id) } }
        )
    }

    @ViewBuilder
    private func accessPointCell(_ row: NearbyRow) -> some View {
        let matched = row.accessPoints.compactMap(device(for:))
        let unique = matched.reduce(into: [Device]()) { list, device in
            if !list.contains(where: { $0.id == device.id }) { list.append(device) }
        }
        if let first = unique.first {
            HStack(spacing: 4) {
                Button {
                    onSelectDevice(first.id)
                } label: {
                    HStack(spacing: 6) {
                        DeviceIcon(kind: first.kind, isOnline: first.isOnline, size: 18)
                        Text(first.displayName).lineLimit(1)
                    }
                }
                .buttonStyle(.link)
                .help("Zobrazit detail zařízení v mé síti")
                if unique.count > 1 {
                    Text("+\(unique.count - 1)").foregroundStyle(.secondary)
                        .help(unique.dropFirst().map(\.displayName).joined(separator: ", "))
                }
            }
        } else {
            let vendors = Set(row.accessPoints.compactMap(\.vendor))
            Text(vendors.count > 1 ? "Více výrobců" : vendors.first ?? "–")
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help(vendors.sorted().joined(separator: ", "))
        }
    }

    // MARK: - Hlavička a prázdné stavy

    private var header: some View {
        HStack(spacing: 12) {
            Picker("Pásmo", selection: $bandFilter) {
                ForEach(BandFilter.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer()
            if model.location.access == .granted {
                ScanStatus(isScanning: model.isWiFiScanning, lastScan: model.lastWiFiScan, interval: model.liveWiFiInterval)
                ScanIntervalMenu()
                let groups = groups
                Text("\(groups.count) \(Plural.networks(groups.count)) · \(groups.map(\.accessPoints.count).reduce(0, +)) AP")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    @ViewBuilder
    private var emptyState: some View {
        if model.lastWiFiScan == nil || model.isWiFiScanning {
            ProgressView("Hledám sítě v okolí…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView("Žádné sítě v dosahu", systemImage: "wifi.slash", description: Text("Mac nezachytil žádnou Wi-Fi síť. Je Wi-Fi zapnutá?"))
        }
    }

    // MARK: - Pomocné

    private func device(for network: WiFiNetwork) -> Device? {
        model.deviceByBSSID[network.bssid].flatMap { id in devices.first { $0.id == id } }
    }

    private func samples(for row: NearbyRow) -> [WiFiSignalHistory.Sample] {
        row.isChild || row.group == nil
            ? model.wifiHistory.samples(for: row.network.bssid)
            : model.wifiHistory.samples(for: Set(row.accessPoints.map(\.bssid)))
    }

    private func channelText(_ row: NearbyRow) -> String {
        guard let group = row.group else { return row.network.channelDescription }
        let channels = Array(Set(group.accessPoints.compactMap(\.channel))).sorted().map(String.init)
        let bands = group.bands.map(\.label).joined(separator: " + ")
        return [channels.joined(separator: ", "), bands].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func signalHelp(_ network: WiFiNetwork) -> String {
        var parts = ["Signál \(network.signalLevel)/10 – \(network.signalLabel)"]
        if let noise = network.noise, let snr = network.snr {
            parts.append("šum \(noise) dBm, odstup \(snr) dB")
        }
        return parts.joined(separator: " · ")
    }
}

/// Řádek tabulky: celá síť (víc AP), síť s jediným AP, nebo jeden AP uvnitř sítě.
private struct NearbyRow: Identifiable {
    let id: String
    /// AP, jehož údaje řádek ukazuje (u skupiny nejsilnější).
    let network: WiFiNetwork
    /// Jen u rozbalitelné skupiny.
    let group: WiFiNetworkGroup?
    let isChild: Bool
    let accessPoints: [WiFiNetwork]

    init(group: WiFiNetworkGroup) {
        id = group.id
        network = group.strongest
        self.group = group
        isChild = false
        accessPoints = group.accessPoints
    }

    init(single group: WiFiNetworkGroup) {
        id = group.id
        network = group.strongest
        self.group = nil
        isChild = false
        accessPoints = group.accessPoints
    }

    init(accessPoint: WiFiNetwork) {
        id = "ap:" + accessPoint.bssid.description
        network = accessPoint
        group = nil
        isChild = true
        accessPoints = [accessPoint]
    }
}

private struct NetworkNameCell: View {
    let row: NearbyRow
    let connectedBSSID: MACAddress?

    private var isConnected: Bool {
        connectedBSSID.map { bssid in row.accessPoints.contains { $0.bssid == bssid } } ?? false
    }

    var body: some View {
        HStack(spacing: 8) {
            if !row.isChild {
                Image(systemName: row.network.ssid == nil ? "wifi.exclamationmark" : "wifi")
                    .foregroundStyle(row.network.quality.color)
                    .frame(width: 18)
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    if row.isChild {
                        Text(row.network.bssid.description).font(.system(.body, design: .monospaced))
                    } else {
                        Text(row.network.ssid ?? (row.group == nil ? "Skrytá síť" : "Skryté sítě"))
                            .fontWeight(.medium)
                            .italic(row.network.ssid == nil)
                    }
                    if isConnected {
                        Chip(text: row.isChild ? "tento Mac" : "připojeno", tint: .accentColor)
                            .help("Tento Mac je připojený k tomuto access pointu")
                    }
                }
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.vertical, 2)
        .textSelection(.enabled)
    }

    private var subtitle: String {
        if row.isChild { return row.network.vendor ?? row.network.band?.label ?? "" }
        if let group = row.group {
            return "\(group.accessPoints.count) \(Plural.accessPoints(group.accessPoints.count)) · " + group.bands.map(\.label).joined(separator: " + ")
        }
        return row.network.bssid.description
    }
}

/// Desetibodová stupnice signálu (-90 až -30 dBm, bod = 6 dBm).
struct SignalMeter: View {
    let rssi: Int

    var body: some View {
        let level = WiFiNetwork.signalLevel(rssi: rssi)
        let color = SignalQuality(rssi: rssi).color
        HStack(spacing: 2) {
            ForEach(0 ..< 10, id: \.self) { index in
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(index < level ? AnyShapeStyle(color.gradient) : AnyShapeStyle(Color.secondary.opacity(0.18)))
                    .frame(width: 7, height: 13)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Signál \(level) z 10")
    }
}

/// Malý graf průběhu signálu.
private struct SignalSparkline: View {
    let samples: [WiFiSignalHistory.Sample]
    let color: Color

    var body: some View {
        if samples.count < 2 {
            Text("–").foregroundStyle(.tertiary)
        } else {
            Chart(samples, id: \.date) { sample in
                LineMark(x: .value("Čas", sample.date), y: .value("dBm", sample.rssi))
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
                    .foregroundStyle(color)
            }
            .chartYScale(domain: -95 ... -25)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartLegend(.hidden)
            .frame(height: 22)
        }
    }
}

private struct SecurityLabel: View {
    let security: WiFiSecurity?

    var body: some View {
        if let security {
            Label {
                Text(security.label)
            } icon: {
                Image(systemName: security.isPasswordless ? "lock.open.fill" : "lock.fill")
            }
            .foregroundStyle(security.isInsecure ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
            .help(help(security))
        } else {
            Text("–").foregroundStyle(.secondary)
        }
    }

    private func help(_ security: WiFiSecurity) -> String {
        switch security {
        case .open: "Otevřená síť – provoz není šifrovaný."
        case .wep, .wpa: "Zastaralé zabezpečení, které jde snadno prolomit."
        case .owe: "Síť bez hesla, ale provoz je šifrovaný (Enhanced Open)."
        default: ""
        }
    }
}

private struct ScanStatus: View {
    let isScanning: Bool
    let lastScan: Date?
    let interval: WiFiScanInterval

    var body: some View {
        HStack(spacing: 6) {
            if isScanning {
                ProgressView().controlSize(.mini)
                Text("Skenuji…")
            } else if let lastScan {
                if interval != .manual {
                    Circle().fill(.green).frame(width: 6, height: 6)
                }
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text("\(interval == .manual ? "Aktualizováno" : "Živě") · před \(age(context.date.timeIntervalSince(lastScan)))")
                        .monospacedDigit()
                }
            }
        }
        .foregroundStyle(.secondary)
        .help(interval == .manual
              ? "Okolí se prohledá tlačítkem Skenovat (a automaticky jednou za 5 minut)."
              : "Dokud je tento přehled otevřený, Mac prohledává okolí \(interval.menuTitle.lowercased()).")
    }

    private func age(_ seconds: TimeInterval) -> String {
        let seconds = max(0, Int(seconds))
        return seconds < 60 ? "\(seconds) s" : "\(seconds / 60) min"
    }
}

/// Volba intervalu živého skenu.
private struct ScanIntervalMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Menu {
            Picker("Skenovat", selection: $model.liveWiFiInterval) {
                ForEach(WiFiScanInterval.allCases) { interval in
                    Text(interval.menuTitle).tag(interval)
                    if interval == .minute1 { Divider() }
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label(model.liveWiFiInterval.title, systemImage: model.liveWiFiInterval == .manual ? "hand.tap" : "timer")
        }
        .menuStyle(.button)
        .buttonStyle(.bordered)
        .controlSize(.small)
        .fixedSize()
        .help("Jak často prohledávat okolní Wi-Fi sítě")
    }
}

/// Výzva k povolení polohy – bez ní macOS nevydá názvy sítí ani BSSID.
private struct LocationRequiredView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("Potřebuji povolení polohy", systemImage: "location.slash")
        } description: {
            Text("Názvy okolních sítí a adresy access pointů prozradí macOS jen aplikaci s povolenou polohou. Polohu samotnou Networker nečte.")
        } actions: {
            Button(model.location.access == .denied ? "Otevřít nastavení polohy" : "Povolit polohu") {
                if model.location.access == .denied {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!)
                } else {
                    model.location.requestIfNeeded()
                }
            }
        }
    }
}

enum Plural {
    static func networks(_ count: Int) -> String {
        switch count {
        case 1: "síť"
        case 2 ... 4: "sítě"
        default: "sítí"
        }
    }

    static func accessPoints(_ count: Int) -> String {
        switch count {
        case 1: "access point"
        case 2 ... 4: "access pointy"
        default: "access pointů"
        }
    }
}
