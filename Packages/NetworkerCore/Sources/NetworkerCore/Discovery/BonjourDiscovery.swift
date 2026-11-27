import Foundation
import Network

public struct BonjourService: Hashable, Sendable, Codable {
    /// Instance name, často „lidské“ jméno zařízení (např. „Obývák“).
    public let name: String
    /// Typ služby, např. `_airplay._tcp`.
    public let type: String
    public let txt: [String: String]
}

/// Prohledání mDNS/Bonjour a dohledání IPv4 adres jednotlivých služeb.
public enum BonjourDiscovery {
    /// Typy, které hledáme. Musí odpovídat `NSBonjourServices` v Info.plist aplikace.
    public static let serviceTypes: [String] = [
        "_airplay._tcp", "_raop._tcp", "_companion-link._tcp", "_apple-mobdev2._tcp",
        "_hap._tcp", "_hap._udp", "_matter._tcp", "_meshcop._udp", "_sleep-proxy._udp",
        "_googlecast._tcp", "_spotify-connect._tcp", "_sonos._tcp", "_amzn-wplay._tcp", "_androidtvremote2._tcp",
        "_ipp._tcp", "_ipps._tcp", "_printer._tcp", "_pdl-datastream._tcp", "_scanner._tcp", "_uscan._tcp",
        "_smb._tcp", "_afpovertcp._tcp", "_nfs._tcp", "_ssh._tcp", "_sftp-ssh._tcp", "_rfb._tcp",
        "_http._tcp", "_https._tcp", "_workstation._tcp", "_adisk._tcp", "_airport._tcp",
    ]

    /// Pseudo-služba s TXT záznamem `_device-info` (model, `osxvers`) – neprochází se, dotazuje se na jméno.
    public static let deviceInfoType = "_device-info._tcp"
    /// Služby, ke kterým Apple zařízení publikují `_device-info` pod stejným jménem.
    static let deviceInfoSourceTypes: Set<String> = [
        "_airplay._tcp", "_companion-link._tcp", "_smb._tcp", "_afpovertcp._tcp", "_rfb._tcp", "_ssh._tcp", "_sftp-ssh._tcp", "_adisk._tcp",
    ]

    /// Rozparsuje TXT rdata (řetězce s délkovým prefixem, `klíč=hodnota`).
    static func parseTXT(_ data: Data) -> [String: String] {
        var result: [String: String] = [:]
        let bytes = [UInt8](data)
        var index = 0
        while index < bytes.count {
            let length = Int(bytes[index])
            index += 1
            guard length > 0, index + length <= bytes.count else { break }
            let entry = String(decoding: bytes[index..<index + length], as: UTF8.self)
            index += length
            if let eq = entry.firstIndex(of: "=") {
                result[String(entry[..<eq])] = String(entry[entry.index(after: eq)...])
            }
        }
        return result
    }

    /// Najde TXT bajty ve výstupu `dns-sd -Q … TXT` („… 34 bytes: 0D 6D 6F …“).
    static func parseDNSSDQueryOutput(_ output: String) -> [String: String]? {
        for line in output.split(separator: "\n") {
            guard let range = line.range(of: "bytes: ") else { continue }
            let bytes = line[range.upperBound...].split(separator: " ").compactMap { UInt8($0, radix: 16) }
            let txt = parseTXT(Data(bytes))
            if !txt.isEmpty { return txt }
        }
        return nil
    }

    /// `_device-info._tcp` se neinzeruje přes PTR (nedá se procházet), je to jen TXT záznam k jménu instance.
    /// Přímý `DNSServiceQueryRecord` ale aplikaci na macOS 27 Local Network Privacy odmítne (`kDNSServiceErr_NoAuth`,
    /// i s typem v `NSBonjourServices`), proto se ptáme přes systémový `dns-sd`.
    static func queryDeviceInfo(name: String) async -> [String: String]? {
        #if os(macOS)
        let escaped = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: ".", with: "\\.")
        let output = try? await Shell.run("/usr/bin/dns-sd", ["-Q", "\(escaped).\(deviceInfoType).local.", "TXT"], timeout: 2)
        return output.flatMap(parseDNSSDQueryOutput)
        #else
        return nil
        #endif
    }

    public static func discover(duration: Duration = .seconds(4)) async -> [IPv4: [BonjourService]] {
        let session = Session()
        session.start(types: serviceTypes)
        try? await Task.sleep(for: duration)
        return await session.finish()
    }

    private final class Session: @unchecked Sendable {
        // Veškerý stav se mění výhradně na `queue`.
        private let queue = DispatchQueue(label: "networker.bonjour")
        private var browsers: [NWBrowser] = []
        private var connections: [NWConnection] = []
        private var seen: Set<String> = []
        private var results: [IPv4: Set<BonjourService>] = [:]
        /// Dotazy na `<jméno>._device-info._tcp` (model, `osxvers`) podle jména instance – běží souběžně s procházením.
        private var deviceInfoTasks: [String: Task<[String: String]?, Never>] = [:]

        func start(types: [String]) {
            queue.async { [self] in
                for type in types {
                    let browser = NWBrowser(for: .bonjourWithTXTRecord(type: type, domain: "local."), using: NWParameters())
                    browser.browseResultsChangedHandler = { [weak self] results, _ in
                        guard let self else { return }
                        for result in results { self.handle(result) }
                    }
                    browser.start(queue: queue)
                    browsers.append(browser)
                }
            }
        }

        func finish() async -> [IPv4: [BonjourService]] {
            let (found, tasks) = await withCheckedContinuation { continuation in
                queue.async { [self] in
                    browsers.forEach { $0.cancel() }
                    connections.forEach { $0.cancel() }
                    browsers.removeAll()
                    connections.removeAll()
                    continuation.resume(returning: (results, deviceInfoTasks))
                }
            }
            var deviceInfo: [String: [String: String]] = [:]
            for (name, task) in tasks {
                if let txt = await task.value { deviceInfo[name] = txt }
            }
            var merged = found
            for (ip, services) in found {
                for service in services {
                    guard let txt = deviceInfo[service.name] else { continue }
                    merged[ip]?.insert(BonjourService(name: service.name, type: BonjourDiscovery.deviceInfoType, txt: txt))
                }
            }
            return merged.mapValues { Array($0) }
        }

        private func handle(_ result: NWBrowser.Result) {
            guard case let .service(name, type, _, _) = result.endpoint else { return }
            let normalizedType = type.hasSuffix(".") ? String(type.dropLast()) : type
            let key = "\(name)|\(normalizedType)"
            guard seen.insert(key).inserted else { return }

            var txt: [String: String] = [:]
            if case let .bonjour(record) = result.metadata {
                txt = record.dictionary
            }
            let service = BonjourService(name: name, type: normalizedType, txt: txt)
            resolve(result.endpoint, service: service)
            if BonjourDiscovery.deviceInfoSourceTypes.contains(normalizedType), deviceInfoTasks[name] == nil {
                deviceInfoTasks[name] = Task { await BonjourDiscovery.queryDeviceInfo(name: name) }
            }
        }

        /// Spojení se otevře jen kvůli resolvování – po získání adresy ho hned zavřeme.
        private func resolve(_ endpoint: NWEndpoint, service: BonjourService) {
            let parameters: NWParameters = service.type.hasSuffix("_udp") ? .udp : .tcp
            if let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
                ip.version = .v4
            }
            let connection = NWConnection(to: endpoint, using: parameters)
            connection.stateUpdateHandler = { [weak self, weak connection] state in
                guard let self, let connection else { return }
                switch state {
                case .ready:
                    if case let .hostPort(host, _)? = connection.currentPath?.remoteEndpoint,
                       case let .ipv4(address) = host {
                        let bytes = [UInt8](address.rawValue)
                        if bytes.count == 4 {
                            let ip = IPv4(bytes.reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
                            self.results[ip, default: []].insert(service)
                        }
                    }
                    connection.cancel()
                case .failed, .waiting:
                    connection.cancel()
                default:
                    break
                }
            }
            connection.start(queue: queue)
            connections.append(connection)
            queue.asyncAfter(deadline: .now() + 3) { [weak connection] in connection?.cancel() }
        }
    }
}
