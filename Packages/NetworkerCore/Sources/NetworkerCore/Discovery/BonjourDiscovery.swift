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
            await withCheckedContinuation { continuation in
                queue.async { [self] in
                    browsers.forEach { $0.cancel() }
                    connections.forEach { $0.cancel() }
                    browsers.removeAll()
                    connections.removeAll()
                    continuation.resume(returning: results.mapValues { Array($0) })
                }
            }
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
