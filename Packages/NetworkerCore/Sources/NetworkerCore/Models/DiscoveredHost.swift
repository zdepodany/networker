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

    /// Model z TXT záznamů – Apple model identifier (`AppleTV11,1`, `MacBookPro18,3`),
    /// model Chromecastu (`md`), tiskárny (`ty`, `product`) nebo z UPnP popisu.
    /// Klíče jsou seřazené podle spolehlivosti napříč všemi službami.
    public var modelIdentifier: String? {
        for key in ["model", "rpMd", "am", "md", "ty", "product"] {
            for service in services {
                guard var value = service.txt[key]?.trimmingCharacters(in: .whitespaces) else { continue }
                // IPP `product` je v závorkách: „(HP LaserJet Pro M404dn)“.
                if key == "product" { value = value.trimmingCharacters(in: CharacterSet(charactersIn: "()")) }
                if !value.isEmpty, value != "Unknown" { return value }
            }
        }
        return upnp?.modelName
    }

    /// Kategorie příslušenství HomeKit (`ci` v TXT `_hap`), např. 17 = IP kamera.
    public var homeKitCategory: Int? {
        services.lazy
            .filter { $0.type.hasPrefix("_hap.") }
            .compactMap { $0.txt["ci"].flatMap { Int($0) } }
            .first
    }
}
