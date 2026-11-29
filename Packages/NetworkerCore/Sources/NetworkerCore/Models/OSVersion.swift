import Foundation

/// Verze operačního systému zařízení. U Apple zařízení se zjišťuje z Bonjour TXT záznamů,
/// u Samsung TV z UPnP `sec:ProductCap` (viz `UPnPInfo.tizenVersion`).
///
/// Zdroje u Apple podle přesnosti:
/// 1. `osvers` (`_airplay`) / `ov` (`_raop`) – přesná verze, hlásí Apple TV a HomePod.
/// 2. `osxvers` (`_device-info`) – číslo řady buildů macOS (`26` = build `26B131` = macOS 27), tj. přesná hlavní verze.
/// 3. Odhad z verze AirPlay (`srcvers`/`vs`) nebo Rapport protokolu (`rpVr`), které se aktualizují spolu s OS.
///    Veřejná tabulka neexistuje, proto se kalibruje podle zařízení se známou verzí (viz `AppleOSVersionEstimator`).
public struct OSVersion: Hashable, Sendable {
    public var version: String
    /// `true` = odhad podle verze AirPlay/Rapport, ne hlášená verze.
    public var isEstimate: Bool
    /// Název systému, pokud ho zdroj určuje (`Tizen`). `nil` = Apple, název se odvodí z modelu (`AppleOSPlatform`).
    public var platform: String?

    public init(version: String, isEstimate: Bool, platform: String? = nil) {
        self.version = version
        self.isEstimate = isEstimate
        self.platform = platform
    }

    /// Hlavní verze, např. `27` pro `27.2.1`.
    public var major: Int? { Int(version.prefix { $0 != "." }) }

    /// Převod `osxvers` (řada buildů macOS) na verzi macOS.
    /// Od macOS 26 (build 25x) je verze = řada + 1, macOS 11–15 = řada − 9, dříve 10.(řada − 4).
    public static func macOSVersion(fromBuildTrain train: Int) -> String? {
        switch train {
        case 25...: "\(train + 1)"
        case 20...24: "\(train - 9)"
        case 5...19: "10.\(train - 4)"
        default: nil
        }
    }

    /// Hlavní číslo verze komponenty (`1005.13.2` → 1005).
    static func componentMajor(_ value: String?) -> Int? {
        value.flatMap { Int($0.prefix { $0 != "." }) }
    }
}

/// Odhad verze OS podle verze AirPlay a Rapport protokolu.
///
/// Kalibrační body jsou dvojice „hlavní verze komponenty → hlavní verze OS“. Zabudované body jsou ověřené
/// na skutečných zařízeních; další se doplňují za běhu ze zařízení, která verzi hlásí přesně (Apple TV, HomePod).
/// Od verze 26 mají všechny Apple systémy stejné číslo, takže bod z Apple TV platí i pro Mac a iPhone –
/// proto se kalibruje jen z verzí ≥ 26.
public struct AppleOSVersionEstimator: Sendable {
    /// Ověřeno: Apple TV 4K s tvOS 27.2.1 hlásí `srcvers=1005.13.2` a `rpVr=715.2`, Mac s macOS 27.2.1 `1005.13.5` a `715.2`.
    static let builtInAirPlay: [Int: Int] = [1005: 27]
    static let builtInRapport: [Int: Int] = [715: 27]

    private(set) var airPlay: [Int: Int]
    private(set) var rapport: [Int: Int]

    public init() {
        airPlay = Self.builtInAirPlay
        rapport = Self.builtInRapport
    }

    /// Přidá kalibrační bod ze zařízení se známou (nikoli odhadnutou) verzí.
    public mutating func learn(osVersion: String, airPlayVersion: String?, rapportVersion: String?) {
        guard let major = OSVersion(version: osVersion, isEstimate: false).major, major >= 26 else { return }
        if let key = OSVersion.componentMajor(airPlayVersion) { airPlay[key] = major }
        if let key = OSVersion.componentMajor(rapportVersion) { rapport[key] = major }
    }

    /// Odhad hlavní verze OS; `nil`, pokud pro danou verzi komponenty nemáme kalibraci.
    public func estimate(airPlayVersion: String?, rapportVersion: String?) -> OSVersion? {
        let major = OSVersion.componentMajor(airPlayVersion).flatMap { airPlay[$0] }
            ?? OSVersion.componentMajor(rapportVersion).flatMap { rapport[$0] }
        return major.map { OSVersion(version: "\($0)", isEstimate: true) }
    }
}

/// Název systému podle Apple model identifieru (`AppleTV14,1` → tvOS).
public enum AppleOSPlatform {
    public static func name(modelIdentifier: String?, kind: DeviceKind? = nil) -> String {
        if let id = modelIdentifier {
            let prefixes: [(String, String)] = [
                ("AppleTV", "tvOS"), ("AudioAccessory", "HomePod OS"), ("iPhone", "iOS"), ("iPod", "iOS"),
                ("iPad", "iPadOS"), ("Watch", "watchOS"), ("RealityDevice", "visionOS"),
                ("Mac", "macOS"), ("iMac", "macOS"),
            ]
            if let match = prefixes.first(where: { id.hasPrefix($0.0) }) { return match.1 }
        }
        switch kind {
        case .phone: return "iOS"
        case .tablet: return "iPadOS"
        case .watch: return "watchOS"
        case .computer: return "macOS"
        case .tv: return "tvOS"
        default: return "Apple OS"
        }
    }
}
