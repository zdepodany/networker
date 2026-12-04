import NetworkerCore
import SwiftData
import SwiftUI

enum SidebarSection: String, Hashable, CaseIterable, Identifiable {
    case map
    case devices
    case nearby
    case internet
    case speed

    var id: String { rawValue }

    /// Sekce pracující se zařízeními (mají inspektor s detailem).
    var showsDevices: Bool { self == .map || self == .devices }

    var title: String {
        switch self {
        case .map: "Mapa sítě"
        case .devices: "Zařízení"
        case .nearby: "Sítě v dosahu"
        case .internet: "Internet"
        case .speed: "Rychlost"
        }
    }

    /// Výzva vyhledávacího pole v toolbaru; `nil` = sekce bez hledání.
    var searchPrompt: String? {
        switch self {
        case .devices: "Hledat zařízení"
        case .nearby: "Hledat síť"
        default: nil
        }
    }

    var symbol: String {
        switch self {
        case .map: "point.3.connected.trianglepath.dotted"
        case .devices: "list.bullet.rectangle"
        case .nearby: "wifi"
        case .internet: "globe"
        case .speed: "speedometer"
        }
    }
}

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \Device.lastSeen, order: .reverse) private var allDevices: [Device]

    @State private var section: SidebarSection = .map
    @State private var selectedDeviceID: Device.ID?
    @State private var showInspector = false
    @State private var deviceSearch = ""
    @State private var networkSearch = ""

    /// Zařízení z aktuální sítě.
    private var devices: [Device] {
        guard let key = model.networkKey else { return allDevices }
        return allDevices.filter { $0.networkKey == key }
    }

    private var selectedDevice: Device? {
        devices.first { $0.id == selectedDeviceID }
    }

    var body: some View {
        NavigationSplitView {
            Sidebar(section: $section, devices: devices)
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
        } detail: {
            Group {
                switch section {
                case .map:
                    TopologyView(devices: devices, selection: $selectedDeviceID)
                case .devices:
                    DeviceListView(devices: devices, selection: $selectedDeviceID, search: deviceSearch)
                case .nearby:
                    NearbyNetworksView(devices: devices, search: networkSearch) { id in
                        section = .devices
                        selectedDeviceID = id
                        showInspector = true
                    }
                case .internet:
                    InternetView()
                case .speed:
                    SpeedTestView()
                }
            }
            .overlay(alignment: .top) {
                if model.lastScanFoundNothing {
                    PermissionBanner()
                        .padding(.top, 12)
                }
            }
            .inspector(isPresented: $showInspector) {
                Group {
                    if let selectedDevice {
                        DeviceDetailView(device: selectedDevice)
                    } else {
                        ContentUnavailableView("Vyber zařízení", systemImage: "cursorarrow.click", description: Text("Klikni na zařízení na mapě nebo v seznamu."))
                    }
                }
                .inspectorColumnWidth(min: 280, ideal: 320, max: 420)
            }
        }
        // Jediné vyhledávací pole pro všechny sekce: dvě `.searchable` v různých
        // podřízených view při přepnutí sekce krátce existují současně a NSToolbar
        // spadne na duplicitní identifikátor položky.
        .modifier(SectionSearch(section: section, deviceSearch: $deviceSearch, networkSearch: $networkSearch))
        .navigationTitle(section.title)
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItemGroup {
                if let phase = model.scanPhase {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(phase.rawValue).font(.callout).foregroundStyle(.secondary)
                    }
                }
                if section == .nearby {
                    Button {
                        Task { await model.refreshWiFi(forceScan: true) }
                    } label: {
                        Label("Skenovat", systemImage: "arrow.clockwise")
                    }
                    .disabled(model.isWiFiScanning)
                    .help("Hned znovu prohledat okolní Wi-Fi sítě")
                } else {
                    Button {
                        Task { await model.scan() }
                    } label: {
                        Label("Skenovat", systemImage: "arrow.clockwise")
                    }
                    .disabled(model.isScanning)
                    .help("Znovu prohledat síť (⌘R)")
                }

                if section.showsDevices {
                    Button {
                        showInspector.toggle()
                    } label: {
                        Label("Detail", systemImage: "sidebar.trailing")
                    }
                    .help("Zobrazit detail zařízení")
                }
            }
        }
        .onChange(of: selectedDeviceID) { _, newValue in
            if newValue != nil { showInspector = true }
        }
        .onChange(of: section) { _, newValue in
            if !newValue.showsDevices { showInspector = false }
        }
    }

    private var subtitle: String {
        if section == .nearby {
            return model.wifiConnection?.ssid.map { "Připojeno k \($0)" } ?? "Wi-Fi sítě v okolí tohoto Macu"
        }
        let online = devices.filter(\.isOnline).count
        guard let lastScan = model.lastScan else { return "\(online) online" }
        return "\(online) online · sken \(lastScan.formatted(.relative(presentation: .named)))"
    }
}

private struct SectionSearch: ViewModifier {
    let section: SidebarSection
    @Binding var deviceSearch: String
    @Binding var networkSearch: String

    func body(content: Content) -> some View {
        if let prompt = section.searchPrompt {
            content.searchable(
                text: section == .nearby ? $networkSearch : $deviceSearch,
                placement: .toolbar,
                prompt: prompt
            )
        } else {
            content
        }
    }
}

private struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @Binding var section: SidebarSection
    let devices: [Device]

    var body: some View {
        List(selection: $section) {
            Section {
                ForEach(SidebarSection.allCases) { item in
                    Label(item.title, systemImage: item.symbol)
                        .badge(badge(for: item))
                        .tag(item)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            NetworkSummaryCard(devices: devices)
                .padding(10)
        }
    }

    private func badge(for item: SidebarSection) -> Int {
        switch item {
        case .devices: devices.filter { $0.isOnline }.count
        case .map, .nearby, .internet, .speed: 0
        }
    }
}

/// Malá karta v sidebaru: stav připojení + základní info o síti.
private struct NetworkSummaryCard: View {
    @Environment(AppModel.self) private var model
    let devices: [Device]

    var body: some View {
        let status = model.monitor.status
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: status.symbol)
                    .foregroundStyle(status.color)
                    .symbolEffect(.pulse, isActive: status == .unknown)
                Text(status.label).font(.headline)
            }
            if let latency = model.monitor.latest(.cloudflare)?.milliseconds {
                Text("Latence \(latency.latencyText)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            if let network = model.network {
                LabeledContent("Síť", value: network.subnet.description)
                LabeledContent("Tento Mac", value: network.address.description)
                if let gateway = network.gateway {
                    LabeledContent("Brána", value: gateway.description)
                }
                Toggle(isOn: Binding(get: { model.isCurrentNetworkTrusted }, set: { model.setTrusted($0) })) {
                    Text("Moje síť")
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
                .help("Ve tvé síti Networker skenuje automaticky každé 2 minuty a upozorní na nová zařízení. V ostatních sítích skenuje jen na požádání.")
                if model.isAutoScanPaused {
                    Label("Automatické skenování je vypnuté – skenuje se jen ručně.", systemImage: "pause.circle")
                        .foregroundStyle(.secondary)
                }
            } else if model.isDisconnected {
                Label("Nejsi připojený k žádné síti", systemImage: "wifi.slash")
                    .foregroundStyle(.secondary)
            }
            let unknown = devices.filter { !$0.isKnown }.count
            if unknown > 0 {
                Label("\(unknown) nepotvrzených zařízení", systemImage: "questionmark.diamond")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .font(.caption)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary.opacity(0.7), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Zobrazí se, když sken nenašel nic kromě routeru – typicky chybí povolení „Lokální síť“.
private struct PermissionBanner: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield")
                .font(.title2)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Networker nevidí další zařízení").font(.headline)
                Text("Povol mu přístup v Nastavení systému → Soukromí a zabezpečení → Lokální síť.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Button("Otevřít nastavení") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
    }
}
