import CoreWLAN
import Foundation
import Network
import NetworkerCore
import Observation
import SwiftData
import UserNotifications

/// Centrální stav aplikace: plánuje skeny, drží monitor internetu a ukládá výsledky do SwiftData.
@MainActor
@Observable
final class AppModel {
    let container: ModelContainer
    let monitor = InternetMonitor(historyStore: InternetHistoryStore(url: InternetHistoryStore.defaultURL))
    let speedTester = SpeedTester()

    private(set) var isScanning = false
    private(set) var scanPhase: ScanPhase?
    private(set) var lastScan: Date?
    private(set) var network: LocalNetworkInfo?
    /// Klíč aktuální sítě – UI zobrazuje jen zařízení z ní.
    private(set) var networkKey: String?
    private(set) var lastScanFoundNothing = false
    /// Mac právě není připojený k žádné lokální síti.
    private(set) var isDisconnected = false
    /// Nadřazené routery mezi naší bránou a internetem (z traceroute).
    private(set) var upstreamHops: [IPv4] = []
    @ObservationIgnored private var lastTrace: (networkKey: String, date: Date)?

    // MARK: Wi-Fi
    let location = LocationAuthorizer()
    /// Access point, ke kterému je Mac právě připojený (vyžaduje povolení polohy).
    private(set) var wifiConnection: WiFiNetwork?
    /// Okolní access pointy (z posledního Wi-Fi skenu), seřazené od nejsilnějšího.
    private(set) var nearbyWiFi: [WiFiNetwork] = []
    /// Zařízení, ke kterému patří BSSID aktuálního připojení.
    private(set) var connectedAPDeviceID: Device.ID?
    /// Wi-Fi sítě, které vysílá dané zařízení (spárováno podle MAC).
    private(set) var wifiByDevice: [Device.ID: [WiFiNetwork]] = [:]
    /// Zařízení z aktuální sítě, které vysílá daný BSSID.
    private(set) var deviceByBSSID: [MACAddress: Device.ID] = [:]
    /// Průběh signálu okolních AP za posledních 10 minut.
    private(set) var wifiHistory = WiFiSignalHistory(window: 600)
    private(set) var lastWiFiScan: Date?
    private(set) var isWiFiScanning = false
    /// Interval Wi-Fi skenu, když je otevřený přehled sítí v dosahu.
    var liveWiFiInterval: WiFiScanInterval {
        didSet { UserDefaults.standard.set(liveWiFiInterval.rawValue, forKey: "nearby.scanInterval") }
    }

    /// Sítě označené jako „Moje síť“ (klíč = MAC brány): jen v nich se skenuje automaticky
    /// a upozorňuje na nová zařízení. V cizích sítích (práce, kavárna) se skenuje jen na požádání –
    /// ping sweep a sondy webových rozhraní by tam mohly porušit pravidla sítě nebo spustit IDS.
    private(set) var trustedNetworks: Set<String>

    var isCurrentNetworkTrusted: Bool {
        networkKey.map { trustedNetworks.contains($0) } ?? false
    }

    /// Aktuální síť není „Moje síť“ → automatické skeny jsou vypnuté, skenuje se jen ručně.
    var isAutoScanPaused: Bool { network != nil && !isCurrentNetworkTrusted }

    /// Interval automatického skenování.
    var autoScanInterval: Duration = .seconds(120)

    @ObservationIgnored private let scanner = NetworkScanner()
    @ObservationIgnored private var autoScanTask: Task<Void, Never>?
    @ObservationIgnored private var pathMonitor: NWPathMonitor?
    @ObservationIgnored private var started = false
    /// Během skenu přišel další požadavek → po dokončení skenujeme znovu
    /// (ručně, pokud aspoň jeden z čekajících požadavků byl ruční).
    @ObservationIgnored private var pendingRescanIsAutomatic: Bool?

    init() {
        do {
            let configuration = ModelConfiguration("Networker")
            container = try ModelContainer(for: Device.self, PresenceEvent.self, configurations: configuration)
        } catch {
            fatalError("Nelze otevřít úložiště: \(error)")
        }
        networkKey = UserDefaults.standard.string(forKey: "lastNetworkKey")
        trustedNetworks = Set(UserDefaults.standard.stringArray(forKey: "trustedNetworks") ?? [])
        liveWiFiInterval = (UserDefaults.standard.object(forKey: "nearby.scanInterval") as? Int)
            .flatMap(WiFiScanInterval.init(rawValue:)) ?? .seconds10
    }

    // MARK: Test rychlosti

    /// Spustí test rychlosti a označí ho aktuální sítí (a SSID, pokud se měří přes Wi-Fi).
    func startSpeedTest() {
        let wifi = CWWiFiClient.shared().interface()
        let ssid = wifi?.interfaceName == network?.interface ? wifi?.ssid() : nil
        speedTester.start(networkKey: networkKey, networkName: ssid)
    }

    /// Čitelný název sítě: SSID z posledního měření v ní, jinak jméno routeru, jinak klíč.
    func networkLabel(for key: String?) -> String {
        guard let key else { return "Neznámá síť" }
        if let ssid = speedTester.history.first(where: { $0.networkKey == key && $0.networkName != nil })?.networkName {
            return ssid
        }
        let gateway = try? container.mainContext.fetch(
            FetchDescriptor<Device>(predicate: #Predicate { $0.networkKey == key && $0.isGateway })
        ).first
        return gateway?.displayName ?? key
    }

    func setTrusted(_ trusted: Bool) {
        guard let networkKey else { return }
        if trusted { trustedNetworks.insert(networkKey) } else { trustedNetworks.remove(networkKey) }
        UserDefaults.standard.set(Array(trustedNetworks), forKey: "trustedNetworks")
        // Nově označená síť se rovnou proskenuje, ať není mapa prázdná až do dalšího cyklu.
        if trusted { Task { await scan(automatic: true) } }
    }

    func start() {
        guard !started else { return }
        started = true
        monitor.start()
        requestNotificationPermission()
        location.onChange = { [weak self] access in
            guard access == .granted else { return }
            Task { await self?.refreshWiFi(forceScan: true) }
        }
        location.requestIfNeeded()
        startPathMonitor()
        autoScanTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.scan(automatic: true)
                guard let interval = self?.autoScanInterval else { return }
                try? await Task.sleep(for: interval)
            }
        }
    }

    /// Sken sítě. Automatický sken (časovač, změna sítě) proběhne jen v síti označené jako „Moje síť“;
    /// jinde se jen zjistí, o jakou síť jde, a čeká se na ruční sken.
    func scan(automatic: Bool = false) async {
        guard !isScanning else {
            pendingRescanIsAutomatic = automatic && (pendingRescanIsAutomatic ?? true)
            return
        }
        isScanning = true
        defer {
            isScanning = false
            scanPhase = nil
            if let automatic = pendingRescanIsAutomatic {
                pendingRescanIsAutomatic = nil
                Task { await scan(automatic: automatic) }
            }
        }

        if automatic {
            // Levné zjištění sítě bez jediného odeslaného paketu.
            guard let identity = await NetworkScanner.identifyNetwork() else {
                handleDisconnected()
                return
            }
            // Úplně první síť, kterou aplikace kdy viděla, je skoro jistě domácí → „Moje síť“.
            if trustedNetworks.isEmpty, UserDefaults.standard.object(forKey: "trustedNetworks") == nil {
                trustedNetworks = [identity.key]
                UserDefaults.standard.set([identity.key], forKey: "trustedNetworks")
            }
            guard trustedNetworks.contains(identity.key) else {
                switchNetwork(to: identity.network, key: identity.key)
                upstreamHops = []
                lastTrace = nil
                Task { await refreshWiFi() }
                return
            }
        }

        let result = await scanner.scan { phase in
            Task { @MainActor [weak self] in self?.scanPhase = phase }
        }
        let context = container.mainContext

        guard let result else {
            handleDisconnected()
            return
        }

        let newKey = DeviceStore.networkKey(for: result)
        // První sken dané sítě je „seznamovací“ – všechno je nové, upozorňovat nemá smysl.
        let isFirstScanOfNetwork = DeviceStore.deviceCount(in: newKey, context: context) == 0

        let summary = DeviceStore.apply(result, to: context)
        switchNetwork(to: result.network, key: newKey)
        lastScan = result.finishedAt
        // Jen tento Mac + router = skoro jistě chybí oprávnění „Lokální síť“.
        lastScanFoundNothing = result.hosts.filter { !$0.isThisDevice && !$0.isGateway }.isEmpty

        traceUpstreamIfNeeded(networkKey: newKey, gateway: result.network.gateway)
        Task { await refreshWiFi() }

        if !isFirstScanOfNetwork, trustedNetworks.contains(newKey) {
            notifyAboutNewDevices(summary.newDeviceIDs, context: context)
        }
    }

    /// Bez připojení: zařízení poslední sítě už nevidíme.
    private func handleDisconnected() {
        if let networkKey { DeviceStore.markNetworkOffline(networkKey, in: container.mainContext) }
        network = nil
        upstreamHops = []
        lastTrace = nil
        isDisconnected = true
        monitor.gateway = nil
        monitor.networkKey = nil
    }

    private func switchNetwork(to network: LocalNetworkInfo, key: String) {
        if let previous = networkKey, previous != key {
            // Přešli jsme do jiné sítě – zařízení té předchozí označíme jako offline.
            DeviceStore.markNetworkOffline(previous, in: container.mainContext)
            lastScanFoundNothing = false
        }
        self.network = network
        networkKey = key
        isDisconnected = false
        UserDefaults.standard.set(key, forKey: "lastNetworkKey")
        monitor.gateway = network.gateway
        monitor.networkKey = key
    }

    /// Trasa ven se mění zřídka – stačí po změně sítě a pak jednou za 10 minut.
    private func traceUpstreamIfNeeded(networkKey: String, gateway: IPv4?) {
        guard let gateway else { upstreamHops = []; return }
        if let lastTrace, lastTrace.networkKey == networkKey, Date().timeIntervalSince(lastTrace.date) < 600 { return }
        if lastTrace?.networkKey != networkKey { upstreamHops = [] }
        lastTrace = (networkKey, Date())
        Task { [weak self] in
            let hops = await UpstreamTracer.trace(gateway: gateway)
            guard let self, self.networkKey == networkKey else { return }
            self.upstreamHops = hops
        }
    }

    // MARK: - Wi-Fi

    /// Načte aktuální připojení (levné, při každém skenu) a jednou za 5 minut prohledá okolní AP.
    func refreshWiFi(forceScan: Bool = false) async {
        guard location.access == .granted else {
            wifiConnection = nil
            nearbyWiFi = []
            connectedAPDeviceID = nil
            wifiByDevice = [:]
            deviceByBSSID = [:]
            return
        }
        wifiConnection = WiFiScanner.currentConnection()
        let due = forceScan || lastWiFiScan.map { Date().timeIntervalSince($0) > 300 } ?? true
        if due, !isWiFiScanning {
            isWiFiScanning = true
            let networks = await WiFiScanner.scanNearby()
            isWiFiScanning = false
            // Připojení čteme znovu – během skenu se mohl změnit signál i AP.
            wifiConnection = WiFiScanner.currentConnection()
            let now = Date()
            lastWiFiScan = now
            nearbyWiFi = networks
            var recorded = networks
            if let wifiConnection, !networks.contains(where: { $0.bssid == wifiConnection.bssid }) {
                recorded.append(wifiConnection)
            }
            wifiHistory.record(recorded, at: now)
        }
        matchWiFiToDevices()
    }

    /// Živý Wi-Fi sken, dokud běží volající task (přehled sítí v dosahu je otevřený).
    /// Interval se počítá od začátku skenu – samotný sken trvá pár sekund.
    /// V ručním režimu se jen jednou proskenuje, pokud ještě nejsou žádná data.
    func runLiveWiFiScan() async {
        guard let interval = liveWiFiInterval.duration else {
            if lastWiFiScan == nil { await refreshWiFi(forceScan: true) }
            return
        }
        // Po změně intervalu nebo návratu do přehledu neskenujeme znovu, pokud jsou data čerstvá.
        if let lastWiFiScan {
            let remaining = interval - .seconds(Date().timeIntervalSince(lastWiFiScan))
            if remaining > .zero { try? await Task.sleep(for: remaining) }
        }
        while !Task.isCancelled {
            let started = ContinuousClock.now
            await refreshWiFi(forceScan: true)
            let remaining = interval - (ContinuousClock.now - started)
            try? await Task.sleep(for: max(remaining, .seconds(1)))
        }
    }

    private func matchWiFiToDevices() {
        guard let networkKey else { return }
        let devices = (try? container.mainContext.fetch(FetchDescriptor<Device>(predicate: #Predicate { $0.networkKey == networkKey }))) ?? []
        // Kandidáti: síťové prvky a brána (doma bývá router zároveň access pointem).
        let candidates: [(id: Device.ID, mac: MACAddress)] = devices.compactMap { device in
            guard device.isGateway || (device.kind.isInfrastructure && !device.isBehindExtender),
                  let mac = device.macAddress.flatMap(MACAddress.init) else { return nil }
            return (device.id, mac)
        }

        var networks = nearbyWiFi
        if let wifiConnection, !networks.contains(where: { $0.bssid == wifiConnection.bssid }) {
            networks.append(wifiConnection)
        }
        var byDevice: [Device.ID: [WiFiNetwork]] = [:]
        var byBSSID: [MACAddress: Device.ID] = [:]
        for network in networks {
            if let id = APMatcher.match(network.bssid, candidates: candidates) {
                byDevice[id, default: []].append(network)
                byBSSID[network.bssid] = id
            }
        }
        wifiByDevice = byDevice.mapValues { $0.sorted { $0.rssi > $1.rssi } }
        deviceByBSSID = byBSSID
        connectedAPDeviceID = wifiConnection.flatMap { APMatcher.match($0.bssid, candidates: candidates) }
    }

    // MARK: - Změny sítě

    private func startPathMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            // Při přepnutí Wi-Fi zůstává rozhraní `en0` – rozhoduje až brána.
            let signature = PathSignature(
                satisfied: path.status == .satisfied,
                interfaces: path.availableInterfaces.map(\.name),
                gateways: path.gateways.map { "\($0)" }
            )
            Task { @MainActor [weak self] in
                self?.handlePathChange(signature)
            }
        }
        monitor.start(queue: DispatchQueue(label: "networker.path"))
        pathMonitor = monitor
    }

    private struct PathSignature: Equatable, Sendable {
        let satisfied: Bool
        let interfaces: [String]
        let gateways: [String]
    }

    @ObservationIgnored private var lastPath: PathSignature?

    private func handlePathChange(_ signature: PathSignature) {
        defer { lastPath = signature }
        guard let lastPath, lastPath != signature else { return }
        // Po změně sítě (jiná Wi-Fi, kabel, odpojení…) chvilku počkáme na DHCP a přeskenujeme.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(signature.satisfied ? 3 : 1))
            await self?.scan(automatic: true)
        }
    }

    // MARK: - Notifikace

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func notifyAboutNewDevices(_ ids: [UUID], context: ModelContext) {
        guard !ids.isEmpty else { return }
        let devices = ids.compactMap { id in
            try? context.fetch(FetchDescriptor<Device>(predicate: #Predicate { $0.id == id })).first
        }
        for device in devices where !device.isKnown {
            let content = UNMutableNotificationContent()
            content.title = "Nové zařízení v síti"
            content.body = "\(device.displayName) (\(device.ipAddress))" + (device.vendor.map { " · \($0)" } ?? "")
            content.sound = .default
            let request = UNNotificationRequest(identifier: device.id.uuidString, content: content, trigger: nil)
            UNUserNotificationCenter.current().add(request)
        }
    }
}

/// Jak často skenovat okolní Wi-Fi v přehledu sítí v dosahu.
enum WiFiScanInterval: Int, CaseIterable, Identifiable {
    case seconds5 = 5
    case seconds10 = 10
    case seconds20 = 20
    case seconds30 = 30
    case minute1 = 60
    case manual = 0

    var id: Int { rawValue }

    /// `nil` = jen ručně.
    var duration: Duration? { self == .manual ? nil : .seconds(rawValue) }

    var title: String {
        switch self {
        case .manual: "Ručně"
        case .minute1: "1 min"
        default: "\(rawValue) s"
        }
    }

    var menuTitle: String {
        switch self {
        case .manual: "Jen ručně"
        case .minute1: "Každou minutu"
        default: "Každých \(rawValue) s"
        }
    }
}
