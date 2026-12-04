import Foundation
import SwiftData

/// Sloučení výsledku skenu do perzistentních `Device` záznamů.
@MainActor
public enum DeviceStore {
    public static let schema: [any PersistentModel.Type] = [Device.self, PresenceEvent.self]

    public struct ApplySummary: Sendable {
        public var newDeviceIDs: [UUID] = []
        public var cameOnline: [UUID] = []
        public var wentOffline: [UUID] = []
    }

    /// Kolik skenů za sebou musí zařízení chybět, než ho označíme jako offline
    /// (telefony ve spánku občas jeden sken vynechají).
    public static let offlineAfterMissedScans = 2

    @discardableResult
    public static func apply(_ result: ScanResult, to context: ModelContext) -> ApplySummary {
        let now = result.finishedAt
        let networkKey = Self.networkKey(for: result)
        var summary = ApplySummary()

        // Dokud neznáme MAC brány, používá se jako klíč podsíť – takové záznamy převedeme.
        let fallbackKey = result.network.subnet.description
        if fallbackKey != networkKey {
            let provisional = (try? context.fetch(FetchDescriptor<Device>(predicate: #Predicate { $0.networkKey == fallbackKey }))) ?? []
            for device in provisional { device.networkKey = networkKey }
        }

        let descriptor = FetchDescriptor<Device>(predicate: #Predicate { $0.networkKey == networkKey })
        let existing = (try? context.fetch(descriptor)) ?? []
        var byMAC: [String: Device] = [:]
        var byIP: [String: Device] = [:]
        // Zařízení za extenderem: identita `MAC|IP`, MAC sama o sobě patří extenderu.
        var byClientKey: [String: Device] = [:]
        var clientsByMAC: [String: [Device]] = [:]
        // Matter uzly bez IPv4: identita podle instance `<fabric>-<node>`, záložně podle hostname.
        var byMatterInstance: [String: Device] = [:]
        var byMatterHostname: [String: Device] = [:]
        for device in existing {
            if let hostname = device.matterHostname {
                byMatterHostname[hostname] = device
                for instance in device.matterInstances { byMatterInstance[instance] = device }
            } else if let mac = device.macAddress {
                if let key = device.extenderClientKey {
                    byClientKey[key] = device
                    clientsByMAC[mac, default: []].append(device)
                } else {
                    byMAC[mac] = device
                }
            } else {
                byIP[device.ipAddress] = device
            }
        }

        // Jedna MAC na více IP → jedno zařízení; primární je hostitel s nejvíc informacemi.
        var groups: [String: [DiscoveredHost]] = [:]
        var withoutMAC: [DiscoveredHost] = []
        for host in result.hosts {
            if let mac = host.mac?.description { groups[mac, default: []].append(host) } else { withoutMAC.append(host) }
        }

        var touched: Set<UUID> = []
        var seen: [Device] = []

        func upsert(_ host: DiscoveredHost, extraIPs: [IPv4]) {
            let mac = host.mac?.description
            let device: Device
            if let mac, let found = byMAC[mac] {
                device = found
            } else if mac == nil, let found = byIP[host.ip.description] {
                device = found
            } else if let mac, let found = byIP[host.ip.description], found.macAddress == nil {
                // Dřív jsme MAC neznali, teď ano – doplníme.
                device = found
                device.macAddress = mac
                byMAC[mac] = device
            } else {
                device = Device(networkKey: networkKey, ipAddress: host.ip.description, macAddress: mac, now: now)
                context.insert(device)
                if let mac { byMAC[mac] = device } else { byIP[host.ip.description] = device }
                summary.newDeviceIDs.append(device.id)
                device.events.append(PresenceEvent(date: now, isOnline: true, ipAddress: host.ip.description))
                // Router a tento Mac nejsou „neznámá“ zařízení.
                device.isKnown = host.isGateway || host.isThisDevice
            }

            // Záznam bez MAC na stejné IP je pozůstatek skenu, kdy MAC nebyla dostupná (chybějící oprávnění).
            if mac != nil, let ghost = byIP[host.ip.description], ghost.macAddress == nil, ghost !== device {
                if device.customName == nil { device.customName = ghost.customName }
                if device.notes.isEmpty { device.notes = ghost.notes }
                if ghost.isKnown { device.isKnown = true }
                byIP[host.ip.description] = nil
                context.delete(ghost)
            }

            update(device, from: host, extraIPs: extraIPs, now: now)
            markSeen(device, ip: host.ip)
        }

        func markSeen(_ device: Device, ip: IPv4) { markSeen(device, address: ip.description) }

        func markSeen(_ device: Device, address: String) {
            if !touched.contains(device.id) { seen.append(device) }
            if !device.isOnline {
                device.isOnline = true
                device.events.append(PresenceEvent(date: now, isOnline: true, ipAddress: address))
                summary.cameOnline.append(device.id)
            }
            touched.insert(device.id)
        }

        /// Zařízení za extenderem – hledáme podle `MAC|IP`, při změně IP podle jména.
        func upsertClient(_ host: DiscoveredHost, mac: String) {
            let key = clientKey(mac: mac, ip: host.ip)
            var device = byClientKey[key].flatMap { touched.contains($0.id) ? nil : $0 }
            if device == nil {
                let name = host.suggestedName
                device = clientsByMAC[mac]?.first { candidate in
                    guard !touched.contains(candidate.id) else { return false }
                    if let name, candidate.discoveredName == name { return true }
                    if let hostname = host.hostname, candidate.hostname == hostname { return true }
                    return false
                }
                if let device, let oldKey = device.extenderClientKey {
                    byClientKey[oldKey] = nil
                    device.extenderClientKey = key
                    byClientKey[key] = device
                }
            }
            let resolved: Device
            if let device {
                resolved = device
            } else {
                resolved = Device(networkKey: networkKey, ipAddress: host.ip.description, macAddress: mac, now: now)
                resolved.extenderClientKey = key
                context.insert(resolved)
                byClientKey[key] = resolved
                clientsByMAC[mac, default: []].append(resolved)
                summary.newDeviceIDs.append(resolved.id)
                resolved.events.append(PresenceEvent(date: now, isOnline: true, ipAddress: host.ip.description))
            }
            // Výrobce podle MAC by byl výrobce extenderu – zahodíme ho.
            var clientHost = host
            clientHost.vendor = nil
            update(resolved, from: clientHost, extraIPs: [], now: now)
            resolved.hasPrivateMAC = false
            markSeen(resolved, ip: host.ip)
        }

        for (mac, hosts) in groups {
            let flagged = hosts.first { $0.isExtender }
            let macOwner = byMAC[mac]
            let isExtenderGroup = flagged != nil || macOwner?.kind == .extender || clientsByMAC[mac] != nil
            guard isExtenderGroup else {
                let sorted = hosts.sorted { score($0) > score($1) }
                upsert(sorted[0], extraIPs: sorted.dropFirst().map(\.ip))
                continue
            }

            // IP extenderu: z detekce v tomto skenu, jinak z uloženého záznamu.
            let extenderIP = flagged?.ip.description ?? macOwner?.ipAddress

            // Dřív sloučený záznam (např. žárovka za extenderem s „další IP“ extenderu) převedeme na klienta,
            // aby si uživatelské jméno ponechalo skutečné zařízení, ne extender.
            if let macOwner, let extenderIP, macOwner.ipAddress != extenderIP, macOwner.kind != .extender {
                let key = "\(mac)|\(macOwner.ipAddress)"
                macOwner.extenderClientKey = key
                macOwner.otherIPAddresses = []
                macOwner.vendor = nil
                macOwner.hasPrivateMAC = false
                byMAC[mac] = nil
                byClientKey[key] = macOwner
                clientsByMAC[mac, default: []].append(macOwner)
            }

            for host in hosts {
                if host.ip.description == extenderIP {
                    var extender = host
                    extender.isExtender = true
                    upsert(extender, extraIPs: [])
                } else {
                    upsertClient(host, mac: mac)
                }
            }
        }
        for host in withoutMAC {
            upsert(host, extraIPs: [])
        }

        // Zařízení přešlo mezi extenderem a routerem: změnila se MAC (za extenderem je vidět jeho MAC)
        // i IP, zůstalo jen jméno. Starý záznam sloučíme do nového, pokud je jméno v tomto skenu jedinečné.
        var nameCounts: [String: Int] = [:]
        for host in result.hosts {
            if let name = host.suggestedName?.lowercased() { nameCounts[name, default: 0] += 1 }
        }
        for device in seen where !device.isGateway && !device.isThisDevice && device.kind != .extender {
            guard let name = device.discoveredName?.lowercased(), nameCounts[name] == 1 else { continue }
            let stale = existing.filter { candidate in
                candidate !== device && !candidate.isDeleted && !touched.contains(candidate.id)
                    && !candidate.isGateway && !candidate.isThisDevice && !candidate.isMatterNode && candidate.kind != .extender
                    && candidate.discoveredName?.lowercased() == name
                    && (candidate.isBehindExtender != device.isBehindExtender || candidate.macAddress == nil)
            }
            for candidate in stale {
                merge(candidate, into: device)
                summary.newDeviceIDs.removeAll { $0 == device.id }
            }
        }

        // Thread zařízení patří do sítě jejího border routeru – víme kterého, jen když je síť jedna.
        let threadNetworkNames = Set(result.threadNetworks.map(\.name))
        for node in result.matterNodes {
            let address = node.primaryAddress ?? node.hostname
            let found = node.instances.lazy.compactMap { byMatterInstance[$0] }.first { !touched.contains($0.id) }
                ?? byMatterHostname[node.hostname].flatMap { touched.contains($0.id) ? nil : $0 }
            let device: Device
            if let found {
                device = found
            } else {
                device = Device(networkKey: networkKey, ipAddress: address, macAddress: nil, now: now)
                context.insert(device)
                summary.newDeviceIDs.append(device.id)
                device.events.append(PresenceEvent(date: now, isOnline: true, ipAddress: address))
            }
            if let old = device.matterHostname, byMatterHostname[old] === device { byMatterHostname[old] = nil }
            device.matterHostname = node.hostname
            byMatterHostname[node.hostname] = device
            // Fabricy přibývají i ubývají (odebrání z Google Home) – držíme aktuální stav.
            device.matterInstances = node.instances
            for instance in node.instances { byMatterInstance[instance] = device }
            device.isThread = node.isThread
            device.ipAddress = address
            device.otherIPAddresses = node.ipv6.filter { $0 != address }
            device.hostname = "\(node.hostname).local"
            applyMatterInfo(node.commissionable, to: device)
            device.vendor = device.matterVendorName
            device.discoveredName = device.matterDeviceName
                ?? device.matterProduct?.name
                ?? device.matterDeviceTypeName.map { "\($0) \(node.shortID)" }
                ?? (node.isThread ? "Thread zařízení " : "Matter zařízení ") + node.shortID
            if threadNetworkNames.count == 1, node.isThread { device.threadNetworkName = threadNetworkNames.first }
            device.serviceTypes = ["_matter._tcp"]
            device.serviceNames = node.instances
            device.lastSeen = now
            device.missedScans = 0
            device.lastLatencyMs = nil
            if !device.kindIsManual {
                device.kind = device.effectiveMatterDeviceType.flatMap(MatterRegistry.kind(forDeviceType:)) ?? .smartHome
            }
            markSeen(device, address: address)
        }

        for device in existing where !touched.contains(device.id) && !device.isDeleted {
            device.missedScans += 1
            if device.isOnline, device.missedScans >= offlineAfterMissedScans {
                device.isOnline = false
                device.isAsleep = false
                device.lastLatencyMs = nil
                device.events.append(PresenceEvent(date: now, isOnline: false, ipAddress: device.ipAddress))
                summary.wentOffline.append(device.id)
            }
        }

        refreshOSVersionEstimates(in: context)
        try? context.save()
        return summary
    }

    /// Doplní odhad verze OS zařízením, která ji nehlásí. Kalibruje se podle všech uložených zařízení
    /// (napříč sítěmi), která verzi hlásí přesně – vztah verze AirPlay/Rapport k OS je všude stejný.
    static func refreshOSVersionEstimates(in context: ModelContext) {
        let devices = (try? context.fetch(FetchDescriptor<Device>())) ?? []
        var estimator = AppleOSVersionEstimator()
        for device in devices where !device.osVersionIsEstimate {
            guard let version = device.osVersion else { continue }
            estimator.learn(osVersion: version, airPlayVersion: device.airPlayVersion, rapportVersion: device.rapportVersion)
        }
        for device in devices where device.osVersion == nil || device.osVersionIsEstimate {
            let estimate = estimator.estimate(airPlayVersion: device.airPlayVersion, rapportVersion: device.rapportVersion)
            device.osVersion = estimate?.version
            device.osVersionIsEstimate = estimate != nil
            device.osName = nil
        }
    }

    /// Opustili jsme síť (jiná Wi-Fi / bez připojení) – její zařízení už nevidíme, označíme je jako offline.
    @discardableResult
    public static func markNetworkOffline(_ networkKey: String, in context: ModelContext, at date: Date = .now) -> Int {
        let descriptor = FetchDescriptor<Device>(predicate: #Predicate { $0.networkKey == networkKey && $0.isOnline })
        let devices = (try? context.fetch(descriptor)) ?? []
        for device in devices {
            device.isOnline = false
            device.isAsleep = false
            device.lastLatencyMs = nil
            device.events.append(PresenceEvent(date: date, isOnline: false, ipAddress: device.ipAddress))
        }
        try? context.save()
        return devices.count
    }

    /// Počet známých zařízení v dané síti (0 = síť vidíme poprvé).
    public static func deviceCount(in networkKey: String, context: ModelContext) -> Int {
        (try? context.fetchCount(FetchDescriptor<Device>(predicate: #Predicate { $0.networkKey == networkKey }))) ?? 0
    }

    public static func networkKey(for result: ScanResult) -> String {
        let gatewayMAC = result.network.gateway.flatMap { gateway in result.hosts.first { $0.ip == gateway }?.mac }
        return networkKey(network: result.network, gatewayMAC: gatewayMAC)
    }

    /// Klíč sítě = MAC brány; dokud ji neznáme, dočasně podsíť.
    nonisolated public static func networkKey(network: LocalNetworkInfo, gatewayMAC: MACAddress?) -> String {
        gatewayMAC?.description ?? network.subnet.description
    }

    static func clientKey(mac: String, ip: IPv4) -> String { "\(mac)|\(ip)" }

    /// Převezme uživatelská data a historii ze staršího záznamu téhož zařízení a starý záznam smaže.
    static func merge(_ old: Device, into device: Device) {
        if device.customName == nil { device.customName = old.customName }
        if device.notes.isEmpty { device.notes = old.notes }
        if old.isKnown { device.isKnown = true }
        if device.mapOffset == nil { device.mapOffset = old.mapOffset }
        if old.kindIsManual, !device.kindIsManual {
            device.kind = old.kind
            device.kindIsManual = true
        }
        device.firstSeen = min(device.firstSeen, old.firstSeen)
        let events = old.events
        old.events = []
        device.events.append(contentsOf: events)
        old.modelContext?.delete(old)
    }

    /// Uloží údaje z režimu párování – přepisuje jen to, co záznam obsahuje.
    static func applyMatterInfo(_ info: MatterCommissionable?, to device: Device) {
        guard let info else { return }
        if let vendorID = info.vendorID {
            if vendorID != device.matterVendorID { device.matterProductID = nil }
            device.matterVendorID = vendorID
        }
        if let productID = info.productID { device.matterProductID = productID }
        if let deviceType = info.deviceType { device.matterDeviceType = deviceType }
        if let name = info.deviceName { device.matterDeviceName = name }
    }

    private static func score(_ host: DiscoveredHost) -> Int {
        host.services.count * 3 + (host.upnp != nil ? 2 : 0) + (host.latency != nil ? 1 : 0) + (host.hostname != nil ? 1 : 0)
    }

    private static func update(_ device: Device, from host: DiscoveredHost, extraIPs: [IPv4], now: Date) {
        device.ipAddress = host.ip.description
        device.otherIPAddresses = extraIPs.map(\.description)
        device.lastSeen = now
        device.missedScans = 0
        device.isGateway = host.isGateway
        device.isThisDevice = host.isThisDevice
        device.hasPrivateMAC = host.mac?.isLocallyAdministered ?? false
        device.lastLatencyMs = host.latency.map { Double($0.components.attoseconds) / 1e15 + Double($0.components.seconds) * 1000 }

        // Nové informace přepisují staré jen pokud jsou k dispozici – Bonjour občas neodpoví.
        if let hostname = host.hostname { device.hostname = hostname }
        if let vendor = host.vendor { device.vendor = vendor }
        if let name = host.suggestedName { device.discoveredName = name }
        if let model = host.modelIdentifier { device.modelIdentifier = model }
        if let version = host.appleAirPlayVersion { device.airPlayVersion = version }
        if let version = host.rapportVersion { device.rapportVersion = version }
        if let os = host.reportedOSVersion {
            device.osVersion = os.version
            device.osVersionIsEstimate = false
            device.osName = os.platform
        }
        if !host.services.isEmpty {
            // `_device-info` není skutečná služba, jen nosič TXT dat (model, verze macOS).
            device.serviceTypes = Array(Set(host.services.map(\.type)).subtracting([BonjourDiscovery.deviceInfoType])).sorted()
            device.serviceNames = Array(Set(host.services.map(\.name))).sorted()
        }
        if let network = host.threadNetworks.first { device.threadNetworkName = network.name }
        // Klidový režim zná jen DDP; jakákoli jiná odpověď (ping bez DDP) znamená, že zařízení nespí.
        device.isAsleep = host.playStation?.isStandby ?? false
        if let version = host.playStation?.systemVersion { device.playStationSystemVersion = version }
        if let upnp = host.upnp {
            device.upnpManufacturer = upnp.manufacturer ?? device.upnpManufacturer
            device.upnpModel = upnp.modelName ?? device.upnpModel
            device.upnpServer = upnp.server ?? device.upnpServer
        }

        applyMatterInfo(host.matterInfo, to: device)
        if !device.kindIsManual {
            var kind = DeviceClassifier.classify(host)
            // Matter typ zpřesní obecnou „chytrou domácnost“ (klimatizace, reproduktor…).
            if kind == .smartHome || kind == .unknown,
               let matterKind = device.effectiveMatterDeviceType.flatMap(MatterRegistry.kind(forDeviceType:)) {
                kind = matterKind
            }
            // Neznámý výsledek nepřepíše dřívější úspěšnou klasifikaci.
            if kind != .unknown || device.kind == .unknown { device.kind = kind }
        }
    }
}
