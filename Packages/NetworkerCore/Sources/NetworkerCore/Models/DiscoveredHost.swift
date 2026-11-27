import Foundation

/// Výsledek jednoho skenu pro jednu IP adresu – sloučená data ze všech zdrojů.
public struct DiscoveredHost: Hashable, Sendable, Identifiable {
    public var id: IPv4 { ip }

    public let ip: IPv4
    public var mac: MACAddress?
    public var hostname: String?
    public var vendor: String?
    public var latency: Duration?
    public var services: [BonjourService] = []
    public var upnp: UPnPInfo?
    public var isGateway = false
    public var isThisDevice = false
    /// Wi-Fi extender (repeater) – zařízení za ním sdílejí jeho MAC adresu.
    public var isExtender = false

    public init(ip: IPv4) {
        self.ip = ip
    }

    /// Nejlepší dostupné „lidské“ jméno.
    public var suggestedName: String? {
        if let name = upnp?.friendlyName { return name }
        // AirPlay / companion-link nesou jméno zařízení, které si uživatel nastavil.
        let preferred = ["_airplay._tcp", "_companion-link._tcp", "_googlecast._tcp", "_hap._tcp", "_smb._tcp", "_spotify-connect._tcp"]
        for type in preferred {
            if let service = services.first(where: { $0.type == type }) {
                if type == "_googlecast._tcp", let fn = service.txt["fn"] { return fn }
                return service.name
            }
        }
        if let name = services.first(where: { !$0.type.hasPrefix("_raop") && !$0.type.hasPrefix("_sleep") && !$0.type.hasPrefix("_meshcop") })?.name {
            return name
        }
        if let hostname { return hostname.replacingOccurrences(of: ".local", with: "") }
        return nil
    }

    /// Apple model identifier z TXT záznamů (např. `AppleTV11,1`, `MacBookPro18,3`).
    public var modelIdentifier: String? {
        for service in services {
            if let model = service.txt["model"] ?? service.txt["rpMd"] ?? service.txt["am"], !model.isEmpty {
                return model
            }
        }
        return upnp?.modelName
    }
}
