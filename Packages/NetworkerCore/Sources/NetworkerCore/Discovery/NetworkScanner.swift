import Darwin
import Foundation

public struct ScanResult: Sendable {
    public let network: LocalNetworkInfo
    public let hosts: [DiscoveredHost]
    public let startedAt: Date
    public let finishedAt: Date
    /// Matter uzly bez IPv4 (typicky Thread zařízení) – v `hosts` nejsou.
    public var matterNodes: [MatterNode] = []
    /// Thread sítě podle border routerů (`_meshcop._udp`).
    public var threadNetworks: [ThreadNetwork] = []
}

public enum ScanPhase: String, Sendable {
    case preparing = "Zjišťuji síť…"
    case probing = "Prohledávám síť…"
    case resolving = "Rozpoznávám zařízení…"
}

/// Orchestrace jednoho skenu: ping sweep + Bonjour + SSDP běží souběžně, pak ARP a reverse DNS.
public actor NetworkScanner {
    /// Jak starý smí být ARP záznam zařízení, které neodpovědělo na ping/Bonjour/SSDP, aby se bralo jako online.
    /// Zařízení v síti má záznam starý jen pár sekund (jádro ho při pingu ověří ARP dotazem),
    /// rezerva pokrývá zařízení, kterým jádro ARP dotaz zrovna neposlalo.
    public static let arpFreshness: TimeInterval = 300

    /// Výsledky detekce extenderů (klíč `IP|MAC`) – webové rozhraní nezkoušíme při každém skenu.
    private var extenderCache: [String: (isExtender: Bool, checkedAt: Date)] = [:]

    public init() {}

    /// Zjistí aktuální síť a její klíč bez odeslání jediného paketu: rozhraní a bránu z routovací
    /// tabulky, MAC brány z ARP cache. Podle klíče se rozhoduje, jestli smí běžet automatický sken.
    public static func identifyNetwork() async -> (network: LocalNetworkInfo, key: String)? {
        guard let network = await LocalNetwork.current() else { return nil }
        var gatewayMAC: MACAddress?
        if let gateway = network.gateway {
            gatewayMAC = await ARPTable.read().first { $0.ip == gateway }?.mac
        }
        return (network, DeviceStore.networkKey(network: network, gatewayMAC: gatewayMAC))
    }

    public func scan(progress: @escaping @Sendable (ScanPhase) -> Void = { _ in }) async -> ScanResult? {
        let startedAt = Date()
        progress(.preparing)
        guard let network = await LocalNetwork.current() else { return nil }

        progress(.probing)
        // Velké sítě (firemní /16 apod.) neskenujeme celé – jen /22 (1022 adres) kolem vlastní adresy.
        let scanSubnet = network.subnet.prefixLength < 22
            ? IPv4Subnet(address: network.address, mask: IPv4(0xFFFF_FC00))
            : network.subnet
        let targets = scanSubnet.hosts().filter { $0 != network.address }
        async let pingResults = ICMPPinger.ping(targets, timeout: .milliseconds(1500))
        async let bonjourResults = BonjourDiscovery.discover(duration: .seconds(4))
        async let ssdpResults = SSDPDiscovery.discover(duration: .seconds(3))
        let (pings, bonjour, ssdp) = await (pingResults, bonjourResults, ssdpResults)

        progress(.resolving)
        // Po sweepu je ARP cache čerstvá – obsahuje i zařízení, která ignorují ping (spící iPhony apod.).
        let arp = await ARPTable.read().filter { network.subnet.contains($0.ip) }

        var hosts: [IPv4: DiscoveredHost] = [:]
        func host(_ ip: IPv4) -> DiscoveredHost { hosts[ip] ?? DiscoveredHost(ip: ip) }

        for (ip, latency) in pings {
            var h = host(ip); h.latency = latency; hosts[ip] = h
        }
        for (ip, services) in bonjour.services where network.subnet.contains(ip) {
            var h = host(ip); h.services = services.sorted { $0.type < $1.type }; hosts[ip] = h
        }
        for (ip, info) in ssdp where network.subnet.contains(ip) {
            var h = host(ip); h.upnp = info; hosts[ip] = h
        }
        // ARP: MAC doplníme každému, kdo se ozval. Samotný ARP záznam ale za důkaz přítomnosti bereme
        // jen když je čerstvý – macOS ho drží až 20 minut i po odchodu zařízení ze sítě.
        let now = Date()
        for entry in arp {
            let alreadySeen = hosts[entry.ip] != nil || entry.ip == network.gateway
            guard alreadySeen || entry.isFresh(maxAge: Self.arpFreshness, now: now) else { continue }
            var h = host(entry.ip); h.mac = entry.mac; hosts[entry.ip] = h
        }

        // Tento počítač.
        var me = host(network.address)
        me.isThisDevice = true
        me.hostname = ProcessInfo.processInfo.hostName
        me.latency = .zero
        if me.mac == nil { me.mac = LocalNetwork.macAddress(of: network.interface) }
        hosts[network.address] = me

        if let gateway = network.gateway {
            var g = host(gateway); g.isGateway = true; hosts[gateway] = g
        }

        let matterNodes = Self.assignMatterNodes(bonjour.matterNodes, to: &hosts, ipv6ByIPv4: bonjour.ipv6ByIPv4, subnet: network.subnet)

        let hostnames = await Self.reverseDNS(Array(hosts.keys))
        for (ip, name) in hostnames where hosts[ip]?.hostname == nil {
            hosts[ip]?.hostname = name
        }

        await detectExtenders(in: &hosts, network: network)

        let vendors = VendorDatabase.shared
        for ip in hosts.keys {
            if let mac = hosts[ip]?.mac { hosts[ip]?.vendor = vendors.vendor(for: mac) }
        }

        await probePlayStations(in: &hosts, arp: arp, network: network)

        let sortedHosts = hosts.values.sorted { $0.ip < $1.ip }
        return ScanResult(
            network: network,
            hosts: sortedHosts,
            startedAt: startedAt,
            finishedAt: Date(),
            matterNodes: matterNodes,
            threadNetworks: sortedHosts.flatMap(\.threadNetworks)
        )
    }

    // MARK: - Matter

    /// Matter uzly, které patří zařízení z IPv4 seznamu (Wi-Fi zásuvka, HomePod jako Matter bridge),
    /// mu přidají službu `_matter._tcp`. Vrátí zbylé uzly – ty mají jen IPv6 (Thread zařízení).
    static func assignMatterNodes(
        _ nodes: [MatterNode],
        to hosts: inout [IPv4: DiscoveredHost],
        ipv6ByIPv4: [IPv4: [String]],
        subnet: IPv4Subnet
    ) -> [MatterNode] {
        var ipByMAC: [String: IPv4] = [:]
        for host in hosts.values { if let mac = host.mac, !host.isExtender { ipByMAC[mac.hexString] = host.ip } }
        var ipByIPv6: [String: IPv4] = [:]
        for (ip, addresses) in ipv6ByIPv4 { for address in addresses { ipByIPv6[address] = ip } }

        var remaining: [MatterNode] = []
        for node in nodes {
            let owner = node.ipv4.first { subnet.contains($0) }
                ?? node.macAddress.flatMap { ipByMAC[$0.hexString] }
                ?? node.ipv6.lazy.compactMap { ipByIPv6[$0] }.first
            guard let owner else {
                remaining.append(node)
                continue
            }
            var host = hosts[owner] ?? DiscoveredHost(ip: owner)
            for instance in node.instances where !host.services.contains(where: { $0.name == instance && $0.type == "_matter._tcp" }) {
                host.services.append(BonjourService(name: instance, type: "_matter._tcp", txt: [:]))
            }
            host.services.sort { $0.type < $1.type }
            if let info = node.commissionable { host.matterInfo = info }
            hosts[owner] = host
        }
        return remaining
    }

    // MARK: - PlayStation

    /// DDP dotaz konzolím Sony. Kandidáti jsou i ze starých ARP záznamů – konzole v klidovém režimu
    /// nereaguje na ping, ale na DDP ano (pokud má v klidu zapnuté síťové funkce).
    private func probePlayStations(in hosts: inout [IPv4: DiscoveredHost], arp: [ARPEntry], network: LocalNetworkInfo) async {
        let vendors = VendorDatabase.shared
        var candidates: [IPv4: MACAddress] = [:]
        for entry in arp where !entry.isLocal && PlayStationDiscovery.isCandidate(vendor: vendors.vendor(for: entry.mac)) {
            candidates[entry.ip] = entry.mac
        }
        for host in hosts.values where PlayStationDiscovery.isCandidate(vendor: host.vendor) {
            if let mac = host.mac { candidates[host.ip] = mac }
        }
        guard !candidates.isEmpty else { return }

        let results = await withTaskGroup(of: (IPv4, PlayStationStatus?).self) { group in
            for ip in candidates.keys { group.addTask { (ip, await PlayStationDiscovery.probe(ip)) } }
            var results: [IPv4: PlayStationStatus] = [:]
            for await (ip, status) in group { if let status { results[ip] = status } }
            return results
        }
        for (ip, status) in results {
            var h = hosts[ip] ?? DiscoveredHost(ip: ip)
            h.playStation = status
            if h.mac == nil, let mac = candidates[ip] {
                h.mac = mac
                h.vendor = vendors.vendor(for: mac)
            }
            hosts[ip] = h
        }
    }

    // MARK: - Extendery

    /// Kandidáti: IP adresy sdílející jednu MAC (typický otisk extenderu s klienty)
    /// a „tichá“ zařízení bez Bonjour/UPnP (extender bez klientů).
    private func detectExtenders(in hosts: inout [IPv4: DiscoveredHost], network: LocalNetworkInfo) async {
        var ipsByMAC: [MACAddress: [IPv4]] = [:]
        for host in hosts.values { if let mac = host.mac { ipsByMAC[mac, default: []].append(host.ip) } }

        let candidates = hosts.values.filter { host in
            guard let mac = host.mac, !host.isGateway, !host.isThisDevice else { return false }
            return (ipsByMAC[mac]?.count ?? 0) > 1 || (host.services.isEmpty && host.upnp == nil)
        }

        let now = Date()
        var toProbe: [IPv4] = []
        for host in candidates {
            let key = "\(host.ip)|\(host.mac!)"
            if let cached = extenderCache[key] {
                // Kladný výsledek platí déle, záporný se po hodině ověří znovu.
                let ttl: TimeInterval = cached.isExtender ? 6 * 3600 : 3600
                if now.timeIntervalSince(cached.checkedAt) < ttl {
                    if cached.isExtender { hosts[host.ip]?.isExtender = true }
                    continue
                }
            }
            toProbe.append(host.ip)
        }
        guard !toProbe.isEmpty else { return }

        let results = await withTaskGroup(of: (IPv4, Bool).self) { group in
            for ip in toProbe { group.addTask { (ip, await ExtenderDetector.isExtender(ip)) } }
            var results: [IPv4: Bool] = [:]
            for await (ip, isExtender) in group { results[ip] = isExtender }
            return results
        }
        for (ip, isExtender) in results {
            guard let mac = hosts[ip]?.mac else { continue }
            extenderCache["\(ip)|\(mac)"] = (isExtender, now)
            if isExtender { hosts[ip]?.isExtender = true }
        }
    }

    // MARK: - Reverse DNS

    static func reverseDNS(_ ips: [IPv4]) async -> [IPv4: String] {
        await withTaskGroup(of: (IPv4, String?).self) { group in
            for ip in ips {
                group.addTask {
                    let name = await withCheckedContinuation { continuation in
                        DispatchQueue.global(qos: .utility).async {
                            continuation.resume(returning: lookup(ip))
                        }
                    }
                    return (ip, name)
                }
            }
            var result: [IPv4: String] = [:]
            for await (ip, name) in group {
                if let name { result[ip] = name }
            }
            return result
        }
    }

    private static func lookup(_ ip: IPv4) -> String? {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr = ip.inAddr
        var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let status = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getnameinfo($0, socklen_t(MemoryLayout<sockaddr_in>.size), &buffer, socklen_t(buffer.count), nil, 0, NI_NAMEREQD)
            }
        }
        guard status == 0 else { return nil }
        let name = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        // Routery často vracejí nic neříkající jména jako „192-168-1-5“.
        guard !name.isEmpty, name != ip.description, !name.allSatisfy({ $0.isNumber || $0 == "-" || $0 == "." }) else { return nil }
        return name
    }
}
