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
    /// Výrobce/produkt/typ z Matter commissionable záznamu (jen v režimu párování).
    public var matterInfo: MatterCommissionable?
    /// Odpověď PlayStation na DDP dotaz (zapnutá / klidový režim).
    public var playStation: PlayStationStatus?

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
        if let name = services.first(where: { !$0.type.hasPrefix("_raop") && !$0.type.hasPrefix("_sleep") && !$0.type.hasPrefix("_meshcop") && !$0.type.hasPrefix("_matter") })?.name {
            return name
        }
        if let name = playStation?.hostName { return name }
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
        return upnp?.modelName ?? playStation?.hostType
    }

    /// Hlášená verze OS: přesná z `osvers`/`ov` (Apple TV, HomePod), hlavní verze macOS z `osxvers` (`_device-info`),
    /// Tizen podle roku platformy (Samsung TV).
    public var reportedOSVersion: OSVersion? {
        if let tizen = upnp?.tizenVersion { return tizen }
        for service in services {
            for key in ["osvers", "ov"] {
                if let value = service.txt[key]?.trimmingCharacters(in: .whitespaces), value.first?.isNumber == true {
                    return OSVersion(version: value, isEstimate: false)
                }
            }
        }
        if let train = services.lazy.compactMap({ $0.txt["osxvers"].flatMap { Int($0) } }).first,
           let version = OSVersion.macOSVersion(fromBuildTrain: train) {
            return OSVersion(version: version, isEstimate: false)
        }
        return nil
    }

    /// Verze AirPlay (`srcvers` v `_airplay`, `vs` v `_raop`) – jen u Apple zařízení,
    /// AirPlay přijímače jiných výrobců (Samsung, LG) mají vlastní číslování.
    public var appleAirPlayVersion: String? {
        for service in services {
            let key: String
            switch service.type {
            case "_airplay._tcp": key = "srcvers"
            case "_raop._tcp": key = "vs"
            default: continue
            }
            guard service.txt["manufacturer"] == nil, service.txt["integrator"] == nil,
                  let model = service.txt["model"] ?? service.txt["am"], Self.isAppleModelIdentifier(model),
                  let value = service.txt[key], !value.isEmpty
            else { continue }
            return value
        }
        return nil
    }

    /// Verze Rapport protokolu (`rpVr` v `_companion-link`) – používá jen Apple.
    public var rapportVersion: String? {
        services.lazy
            .filter { $0.type == "_companion-link._tcp" }
            .compactMap { $0.txt["rpVr"] }
            .first { !$0.isEmpty }
    }

    /// Apple model identifier má tvar `Název<číslo>,<číslo>` (`Mac15,3`, `AppleTV14,1`).
    static func isAppleModelIdentifier(_ value: String) -> Bool {
        value.wholeMatch(of: /[A-Za-z]+\d+,\d+/) != nil
    }

    /// Thread sítě, pro které je zařízení border routerem (`_meshcop._udp`, TXT `nn`).
    public var threadNetworks: [ThreadNetwork] {
        services
            .filter { $0.type == "_meshcop._udp" }
            .compactMap { service in
                guard let name = service.txt["nn"], !name.isEmpty else { return nil }
                return ThreadNetwork(name: name, borderRouterIP: ip, borderRouterVendor: service.txt["vn"], borderRouterModel: service.txt["mn"])
            }
    }

    /// Kategorie příslušenství HomeKit (`ci` v TXT `_hap`), např. 17 = IP kamera.
    public var homeKitCategory: Int? {
        services.lazy
            .filter { $0.type.hasPrefix("_hap.") }
            .compactMap { $0.txt["ci"].flatMap { Int($0) } }
            .first
    }
}
