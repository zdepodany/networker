import NetworkerCore
import SwiftData
import SwiftUI

struct DeviceDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppModel.self) private var model
    @Bindable var device: Device
    @State private var confirmDelete = false
    /// Nalezené webové rozhraní (zjišťuje se při otevření detailu).
    @State private var webInterface: URL?
    @State private var wakeMessage: String?
    @State private var wakeFailed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                if !device.isKnown { unknownBanner }
                networkSection
                if canWake || webInterface != nil { actionsSection }
                if device.isThisDevice { thisMacWiFiSection }
                if let networks = model.wifiByDevice[device.id], !networks.isEmpty { broadcastSection(networks) }
                if device.isMatterNode || device.threadNetworkName != nil || device.matterVendorID != nil { matterSection }
                identificationSection
                if !device.serviceTypes.isEmpty && !device.isMatterNode { servicesSection }
                historySection
                notesSection

                if !device.isGateway && !device.isThisDevice {
                    Button("Zapomenout zařízení", role: .destructive) { confirmDelete = true }
                        .buttonStyle(.borderless)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(18)
        }
        .task(id: "\(device.ipAddress)|\(device.isOnline)") {
            webInterface = nil
            guard device.isOnline, !device.isThisDevice, !device.isMatterNode,
                  let ip = IPv4(device.ipAddress) else { return }
            webInterface = await WebInterface.find(ip)
        }
        .onChange(of: device.id) { wakeMessage = nil }
        .confirmationDialog("Zapomenout \(device.displayName)?", isPresented: $confirmDelete) {
            Button("Zapomenout", role: .destructive) {
                context.delete(device)
                try? context.save()
            }
        } message: {
            Text("Smaže se i historie připojení. Pokud je zařízení v síti, při dalším skenu se objeví znovu jako nové.")
        }
    }

    // MARK: - Sekce

    private var header: some View {
        VStack(spacing: 12) {
            DeviceIcon(kind: device.kind, isOnline: device.isOnline, size: 72, isThread: device.isThread, isAsleep: device.isAsleep)
                .shadow(color: device.kind.color.opacity(0.4), radius: 14, y: 4)
            TextField("Název", text: Binding(
                get: { device.customName ?? "" },
                set: { device.customName = $0.isEmpty ? nil : $0 }
            ), prompt: Text(device.discoveredName ?? device.displayName))
                .textFieldStyle(.plain)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
            HStack(spacing: 6) {
                StatusDot(isOnline: device.isOnline, isAsleep: device.isAsleep)
                Text(device.statusText)
                    .font(.callout).foregroundStyle(.secondary)
            }
            Picker("Typ", selection: Binding(
                get: { device.kind },
                set: { device.kind = $0; device.kindIsManual = true }
            )) {
                ForEach(DeviceKind.allCases) { kind in
                    Label(kind.label, systemImage: kind.symbol).tag(kind)
                }
            }
            .labelsHidden()
            .fixedSize()
        }
        .frame(maxWidth: .infinity)
    }

    private var unknownBanner: some View {
        HStack {
            Label("Nové zařízení", systemImage: "questionmark.diamond.fill")
                .foregroundStyle(.orange)
            Spacer()
            Button("Znám ho") { device.isKnown = true }
                .controlSize(.small)
        }
        .padding(10)
        .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    }

    private var networkSection: some View {
        DetailSection("Síť") {
            if device.isMatterNode {
                matterNetworkRows
            } else {
                ipNetworkRows
            }
        }
    }

    @ViewBuilder
    private var matterNetworkRows: some View {
        DetailRow("IPv6 adresa", device.ipAddress, monospaced: true)
        if !device.otherIPAddresses.isEmpty {
            DetailRow("Další IPv6", device.otherIPAddresses.joined(separator: "\n"), monospaced: true)
        }
        if let hostname = device.hostname { DetailRow("Hostname", hostname, monospaced: true) }
        Text(device.isThread
             ? "Zařízení v Thread síti – s Wi-Fi sítí komunikuje jen přes IPv6 přes border router. Nemá IPv4 ani MAC adresu a na ping neodpovídá; přítomnost se pozná podle mDNS záznamu."
             : "Matter zařízení, které se ohlašuje jen přes IPv6. Pozná se podle mDNS záznamu.")
            .font(.caption).foregroundStyle(.secondary)
    }

    private var matterSection: some View {
        DetailSection(device.isMatterNode || device.matterVendorID != nil ? "Matter" : "Thread") {
            if let vendor = device.matterVendorName ?? device.matterVendorID.map({ "ID \($0)" }) {
                DetailRow("Výrobce", vendor)
            }
            if let product = device.matterProduct?.name {
                DetailRow("Produkt", product)
            } else if let productID = device.matterProductID {
                DetailRow("Produkt", "ID \(productID)")
            }
            if let type = device.matterDeviceTypeName { DetailRow("Typ", type) }
            if let name = device.matterDeviceName { DetailRow("Hlášené jméno", name) }
            if device.isMatterNode {
                DetailRow("Ekosystémy", "\(device.matterFabricCount) \(fabricWord(device.matterFabricCount))")
                if device.isThread { DetailRow("Thread síť", device.threadNetworkName ?? "Neurčená") }
                if device.matterVendorID == nil {
                    Text("Výrobce a typ zařízení se zjistí, když ho v aplikaci Domácnost přepneš do režimu párování (Nastavení příslušenství → Zapnout režim párování). Stačí jednou, údaje se uloží.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if !device.isMatterNode, let network = device.threadNetworkName {
                DetailRow("Thread síť", network)
                Text("Thread border router – propojuje Thread zařízení (senzory, tlačítka…) s Wi-Fi sítí.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func fabricWord(_ count: Int) -> String {
        switch count {
        case 1: "fabric"
        case 2...4: "fabricy"
        default: "fabriců"
        }
    }

    @ViewBuilder
    private var ipNetworkRows: some View {
        DetailRow("IP adresa", device.ipAddress, monospaced: true)
        if !device.otherIPAddresses.isEmpty {
            DetailRow("Další IP", device.otherIPAddresses.joined(separator: ", "), monospaced: true)
        }
        DetailRow("MAC adresa", device.macAddress ?? "–", monospaced: true)
        if device.isBehindExtender {
            Text("Připojeno přes Wi-Fi extender – MAC adresa patří extenderu, skutečnou MAC zařízení router nevidí.")
                .font(.caption).foregroundStyle(.secondary)
        } else if device.kind == .extender {
            Text("Zařízení připojená přes tento extender sdílejí jeho MAC adresu.")
                .font(.caption).foregroundStyle(.secondary)
        } else if device.hasPrivateMAC {
            Text("Soukromá Wi-Fi adresa – zařízení si ji náhodně vygenerovalo, výrobce proto nelze určit.")
                .font(.caption).foregroundStyle(.secondary)
        }
        if let hostname = device.hostname { DetailRow("Hostname", hostname) }
        if device.isOnline, let latency = device.lastLatencyMs, !device.isThisDevice {
            DetailRow("Latence", latency.latencyText)
            }
    }

    // MARK: - Akce

    /// MAC, na kterou má smysl poslat magic packet. Za extenderem patří MAC extenderu,
    /// Mac sám sebe nebudí a router nespí.
    private var wakeMAC: MACAddress? {
        guard !device.isThisDevice, !device.isGateway, !device.isMatterNode, !device.isBehindExtender,
              let mac = device.macAddress.flatMap(MACAddress.init), !mac.isPrivacyPlaceholder else { return nil }
        return mac
    }

    private var canWake: Bool { wakeMAC != nil }

    private var actionsSection: some View {
        DetailSection("Akce") {
            HStack(spacing: 8) {
                if let webInterface {
                    Button("Webové rozhraní", systemImage: "safari") { NSWorkspace.shared.open(webInterface) }
                        .help(webInterface.absoluteString)
                }
                if let mac = wakeMAC {
                    Button("Probudit", systemImage: "power") { wake(mac) }
                        .help("Wake-on-LAN – pošle do sítě magic packet pro \(mac)")
                }
            }
            .controlSize(.small)
            if let wakeMessage {
                Text(wakeMessage)
                    .font(.caption)
                    .foregroundStyle(wakeFailed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            } else if canWake, !device.isOnline {
                Text("Probuzení funguje, jen pokud má zařízení Wake-on-LAN zapnuté (typicky počítače a NAS připojené kabelem).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func wake(_ mac: MACAddress) {
        do {
            try WakeOnLAN.wake(mac, subnet: model.network?.subnet)
            wakeFailed = false
            wakeMessage = "Magic packet odeslán. Za chvíli se síť znovu proskenuje – pokud se zařízení probudilo, objeví se online."
            Task {
                try? await Task.sleep(for: .seconds(20))
                await model.scan()
            }
        } catch {
            wakeFailed = true
            wakeMessage = error.localizedDescription
        }
    }

    // MARK: - Wi-Fi

    private var thisMacWiFiSection: some View {
        DetailSection("Wi-Fi") {
            switch model.location.access {
            case .granted:
                if let connection = model.wifiConnection {
                    let ap = model.connectedAPDeviceID.flatMap { id in
                        try? context.fetch(FetchDescriptor<Device>(predicate: #Predicate { $0.id == id })).first
                    }
                    DetailRow("Access point", ap?.displayName ?? "Nerozpoznaný")
                    if let ssid = connection.ssid { DetailRow("Síť", ssid) }
                    DetailRow("BSSID", connection.bssid.description, monospaced: true)
                    DetailRow("Pásmo", bandText(connection))
                    DetailRow("Signál", "\(connection.rssi) dBm · \(connection.signalLabel)")
                    if ap == nil {
                        Text("BSSID neodpovídá MAC adrese žádného nalezeného síťového prvku.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text("Mac není připojený přes Wi-Fi.").font(.callout).foregroundStyle(.secondary)
                }
            case .notDetermined, .denied:
                Text("Ke kterému access pointu je Mac připojený, prozradí macOS jen s povolením polohy. Polohu samotnou Networker nečte.")
                    .font(.caption).foregroundStyle(.secondary)
                Button(model.location.access == .denied ? "Otevřít nastavení polohy" : "Povolit polohu") {
                    if model.location.access == .denied {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!)
                    } else {
                        model.location.requestIfNeeded()
                    }
                }
                .controlSize(.small)
            }
        }
    }

    private func broadcastSection(_ networks: [WiFiNetwork]) -> some View {
        DetailSection("Vysílá Wi-Fi") {
            ForEach(networks) { network in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(network.ssid ?? "Skrytá síť")
                            if network.bssid == model.wifiConnection?.bssid {
                                Image(systemName: "laptopcomputer").foregroundStyle(.tint)
                                    .help("Tento Mac je připojený sem")
                            }
                        }
                        Text(network.bssid.description).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(network.rssi) dBm").monospacedDigit()
                        Text(bandText(network)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
            }
            Text("Síla signálu je měřená z tohoto Macu.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func bandText(_ network: WiFiNetwork) -> String {
        [network.band?.label, network.channel.map { "kanál \($0)" }, network.channelWidth.map { "\($0) MHz" }].compactMap { $0 }.joined(separator: " · ")
    }

    private var identificationSection: some View {
        DetailSection("Identifikace") {
            DetailRow("Výrobce", device.vendor ?? device.upnpManufacturer ?? "Neznámý")
            if let model = device.modelDescription { DetailRow("Model", model) }
            if let identifier = device.modelIdentifier, identifier != device.modelDescription {
                DetailRow("Identifikátor", identifier)
            }
            if let os = device.osDescription {
                DetailRow("Systém", os)
                    .help(device.osVersionIsEstimate
                          ? "Odhad podle verze AirPlay/Rapport – zařízení verzi systému přímo nehlásí."
                          : "Verze hlášená zařízením (Bonjour / UPnP).")
            }
            if let version = device.playStationSystemVersion {
                DetailRow("Systémový software", version)
                    .help("Hodnota system-version z Remote Play discovery – převod na verzi z menu konzole zatím není ověřený.")
            }
            if let server = device.upnpServer { DetailRow("UPnP server", server) }
            DetailRow("Poprvé viděno", device.firstSeen.formatted(date: .abbreviated, time: .shortened))
            Toggle("Známé zařízení", isOn: $device.isKnown)
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }

    private var servicesSection: some View {
        DetailSection("Služby") {
            FlowLayout {
                ForEach(device.serviceTypes, id: \.self) { type in
                    Chip(text: ServiceNames.label(for: type), tint: device.kind.color)
                        .help(type)
                }
            }
        }
    }

    private var historySection: some View {
        DetailSection("Historie připojení") {
            let events = Array(device.sortedEvents.prefix(12))
            if events.isEmpty {
                Text("Zatím žádné záznamy.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(Array(events.enumerated()), id: \.offset) { index, event in
                HStack(alignment: .top, spacing: 10) {
                    VStack(spacing: 0) {
                        Circle()
                            .fill(event.isOnline ? Color.green : Color.secondary)
                            .frame(width: 9, height: 9)
                            .padding(.top, 4)
                        if index < events.count - 1 {
                            Rectangle().fill(.separator).frame(width: 1).frame(maxHeight: .infinity)
                        }
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(event.isOnline ? "Připojeno" : "Odpojeno").font(.callout.weight(.medium))
                        Text("\(event.date.formatted(date: .abbreviated, time: .shortened)) · \(event.ipAddress)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var notesSection: some View {
        DetailSection("Poznámky") {
            TextField("Např. kde zařízení je, komu patří…", text: $device.notes, axis: .vertical)
                .lineLimit(2...6)
                .textFieldStyle(.roundedBorder)
        }
    }
}

private struct DetailSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 8) { content }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

private struct DetailRow: View {
    let label: String
    let value: String
    var monospaced = false

    init(_ label: String, _ value: String, monospaced: Bool = false) {
        self.label = label
        self.value = value
        self.monospaced = monospaced
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .font(monospaced ? .system(.body, design: .monospaced) : .body)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .font(.callout)
    }
}
