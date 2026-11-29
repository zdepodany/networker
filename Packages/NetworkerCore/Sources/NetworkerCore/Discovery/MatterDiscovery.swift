import Foundation

/// Matter uzel z operačního mDNS záznamu `_matter._tcp`, seskupený podle hostname.
///
/// Instance se jmenuje `<CompressedFabricID>-<NodeID>` a nenese jméno ani výrobce. Jedno zařízení
/// ve více fabricích (Apple Home, Google Home…) má víc instancí se stejným hostname.
/// Hostname je u Wi-Fi/Ethernet zařízení MAC adresa (12 hex znaků), u Thread zařízení
/// extended address (16 hex znaků). Thread zařízení mají jen IPv6 adresy za border routerem.
public struct MatterNode: Hashable, Sendable {
    /// Hostname bez `.local` (např. `FE2747E1AD8D4D73`).
    public let hostname: String
    /// Jména instancí `<fabric>-<node>`, seřazená.
    public let instances: [String]
    public let ipv4: [IPv4]
    /// IPv6 adresy malými písmeny, bez `%rozhraní`.
    public let ipv6: [String]
    /// Výrobce, produkt a typ – jen když je zařízení zrovna v režimu párování.
    public let commissionable: MatterCommissionable?

    public init(hostname: String, instances: [String], ipv4: [IPv4] = [], ipv6: [String] = [], commissionable: MatterCommissionable? = nil) {
        self.hostname = hostname
        self.instances = instances.sorted()
        self.ipv4 = ipv4
        self.ipv6 = ipv6
        self.commissionable = commissionable
    }

    private var isHex: Bool { !hostname.isEmpty && hostname.allSatisfy(\.isHexDigit) }

    /// Thread zařízení – hostname je 64bitová extended address.
    public var isThread: Bool { isHex && hostname.count == 16 }

    /// MAC adresa, pokud hostname vypadá jako MAC (Wi-Fi/Ethernet Matter zařízení).
    public var macAddress: MACAddress? {
        guard isHex, hostname.count == 12 else { return nil }
        let bytes = stride(from: 0, to: 12, by: 2).compactMap { offset -> UInt8? in
            let start = hostname.index(hostname.startIndex, offsetBy: offset)
            return UInt8(hostname[start..<hostname.index(start, offsetBy: 2)], radix: 16)
        }
        return MACAddress(bytes: bytes)
    }

    /// Počet fabriců (ekosystémů), ve kterých je zařízení spárované.
    public var fabricCount: Int { Set(instances.compactMap { $0.split(separator: "-").first }).count }

    /// Adresa k zobrazení: nejdřív globální/ULA IPv6, link-local až nakonec.
    public var primaryAddress: String? {
        ipv4.first?.description ?? ipv6.first { !$0.hasPrefix("fe80") } ?? ipv6.first
    }

    /// Krátký identifikátor do výchozího jména (konec extended address / MAC).
    public var shortID: String { String(hostname.suffix(4)) }
}

/// Thread síť z `_meshcop._udp` border routeru.
public struct ThreadNetwork: Hashable, Sendable {
    public let name: String
    public let borderRouterIP: IPv4
    public let borderRouterVendor: String?
    public let borderRouterModel: String?
}

/// Adresy služby dohledané přes `dns-sd` (hostname + A/AAAA záznamy).
struct HostResolution: Sendable {
    var hostname: String
    var ipv4: [IPv4] = []
    var ipv6: [String] = []
    /// TXT záznam z výstupu `dns-sd -L` – v appce ho `NWBrowser` nedodá (Local Network Privacy).
    var txt: [String: String] = [:]
}

enum MatterDiscovery {
    /// Hostname z výstupu `dns-sd -L` („… can be reached at FE2747E1AD8D4D73.local.:5540 (interface 11)“).
    static func parseResolveOutput(_ output: String) -> String? {
        for line in output.split(separator: "\n") {
            guard let range = line.range(of: "can be reached at ") else { continue }
            let target = line[range.upperBound...].split(separator: " ").first.map(String.init) ?? ""
            // `host.local.:5540` → `host`
            var host = target.split(separator: ":").first.map(String.init) ?? target
            for suffix in [".", ".local"] where host.hasSuffix(suffix) { host.removeLast(suffix.count) }
            if !host.isEmpty { return host }
        }
        return nil
    }

    /// TXT z výstupu `dns-sd -L` – řádek za „can be reached at“, páry `klíč=hodnota` oddělené mezerou,
    /// mezery a zpětná lomítka v hodnotách escapované zpětným lomítkem.
    static func parseResolveTXT(_ output: String) -> [String: String] {
        let lines = output.split(separator: "\n", omittingEmptySubsequences: false)
        guard let index = lines.firstIndex(where: { $0.contains("can be reached at ") }),
              index + 1 < lines.count, lines[index + 1].hasPrefix(" ")
        else { return [:] }
        var tokens: [String] = []
        var current = ""
        var escaped = false
        for character in lines[index + 1] {
            if escaped {
                current.append(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == " " {
                if !current.isEmpty { tokens.append(current) }
                current = ""
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        var txt: [String: String] = [:]
        for token in tokens {
            let parts = token.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let key = parts.first, !key.isEmpty else { continue }
            txt[String(key)] = parts.count > 1 ? String(parts[1]) : ""
        }
        return txt
    }

    /// Adresy z výstupu `dns-sd -G v4v6 host.local` (sloupce: čas, A/R, flags, IF, hostname, adresa, TTL).
    static func parseAddressOutput(_ output: String) -> (ipv4: [IPv4], ipv6: [String]) {
        var ipv4: [IPv4] = []
        var ipv6: [String] = []
        for line in output.split(separator: "\n") where !line.contains("No Such Record") {
            let columns = line.split(separator: " ", omittingEmptySubsequences: true)
            guard columns.count >= 6, columns[1] == "Add" else { continue }
            let address = columns[5]
            if address.contains(":") {
                let value = compressIPv6(address.split(separator: "%").first.map { $0.lowercased() } ?? "")
                if !value.isEmpty, !ipv6.contains(value) { ipv6.append(value) }
            } else if let ip = IPv4(String(address)), ip.value != 0, !ipv4.contains(ip) {
                ipv4.append(ip)
            }
        }
        return (ipv4, ipv6)
    }

    /// `fdeb:4242:50f2:0000:4196:…` → `fdeb:4242:50f2:0:4196:…` (systémový zápis přes `inet_ntop`).
    static func compressIPv6(_ value: String) -> String {
        var address = in6_addr()
        guard inet_pton(AF_INET6, value, &address) == 1 else { return value }
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        guard inet_ntop(AF_INET6, &address, &buffer, socklen_t(buffer.count)) != nil else { return value }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// 16 bajtů IPv6 → text ve stejném tvaru jako `compressIPv6`.
    static func formatIPv6(_ bytes: Data) -> String {
        guard bytes.count == 16 else { return "" }
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        let ok = bytes.withUnsafeBytes { raw in
            inet_ntop(AF_INET6, raw.baseAddress, &buffer, socklen_t(buffer.count)) != nil
        }
        guard ok else { return "" }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// Hostname a TXT instance přes `dns-sd -L` – `NWBrowser` hostname neprozradí (a v appce ani TXT)
    /// a `DNSServiceResolve` aplikaci Local Network Privacy odmítá stejně jako `DNSServiceQueryRecord`.
    static func resolveHostname(instance: String, type: String) async -> (hostname: String, txt: [String: String])? {
        #if os(macOS)
        guard let output = try? await Shell.run("/usr/bin/dns-sd", ["-L", instance, type, "local."], timeout: 1.5),
              let hostname = parseResolveOutput(output)
        else { return nil }
        return (hostname, parseResolveTXT(output))
        #else
        return nil
        #endif
    }

    static func resolveAddresses(hostname: String) async -> (ipv4: [IPv4], ipv6: [String]) {
        #if os(macOS)
        let output = try? await Shell.run("/usr/bin/dns-sd", ["-G", "v4v6", "\(hostname).local."], timeout: 1.5)
        return output.map(parseAddressOutput) ?? ([], [])
        #else
        return ([], [])
        #endif
    }
}

/// Sdílí dotazy na adresy jednoho hostname – zařízení ve dvou fabricích má dvě instance.
actor HostAddressResolver {
    private var tasks: [String: Task<(ipv4: [IPv4], ipv6: [String]), Never>] = [:]

    func resolve(instance: String, type: String) async -> HostResolution? {
        guard let resolved = await MatterDiscovery.resolveHostname(instance: instance, type: type) else { return nil }
        let hostname = resolved.hostname
        let task = tasks[hostname] ?? Task { await MatterDiscovery.resolveAddresses(hostname: hostname) }
        tasks[hostname] = task
        let addresses = await task.value
        return HostResolution(hostname: hostname, ipv4: addresses.ipv4, ipv6: addresses.ipv6, txt: resolved.txt)
    }
}
