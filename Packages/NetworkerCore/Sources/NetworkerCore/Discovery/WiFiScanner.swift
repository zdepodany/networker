import Foundation
#if canImport(CoreWLAN)
import CoreWLAN
#endif

/// Frekvenční pásmo Wi-Fi.
public enum WiFiBand: Int, Hashable, Sendable, CaseIterable, Comparable {
    case ghz2 = 2
    case ghz5 = 5
    case ghz6 = 6

    public var label: String {
        switch self {
        case .ghz2: "2,4 GHz"
        case .ghz5: "5 GHz"
        case .ghz6: "6 GHz"
        }
    }

    public static func < (lhs: WiFiBand, rhs: WiFiBand) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Zabezpečení sítě (nejsilnější režim, který AP nabízí).
public enum WiFiSecurity: Hashable, Sendable {
    case open
    /// Enhanced Open – šifrovaná, ale bez hesla.
    case owe
    case wep
    case wpa
    case wpa2
    /// WPA2/WPA3 přechodový režim.
    case wpa3Transition
    case wpa3
    case wpa2Enterprise
    case wpa3Enterprise
    case unknown

    public var label: String {
        switch self {
        case .open: "Otevřená"
        case .owe: "Enhanced Open"
        case .wep: "WEP"
        case .wpa: "WPA"
        case .wpa2: "WPA2"
        case .wpa3Transition: "WPA2/WPA3"
        case .wpa3: "WPA3"
        case .wpa2Enterprise: "WPA2 Enterprise"
        case .wpa3Enterprise: "WPA3 Enterprise"
        case .unknown: "Neznámé"
        }
    }

    /// Provoz jde vzduchem nešifrovaně nebo se šifrováním, které jde snadno prolomit.
    public var isInsecure: Bool { self == .open || self == .wep || self == .wpa }

    /// Síť nemá heslo (otevřená nebo OWE).
    public var isPasswordless: Bool { self == .open || self == .owe }
}

/// Generace Wi-Fi podle nejvyššího podporovaného PHY režimu.
public enum WiFiStandard: Int, Hashable, Sendable, Comparable {
    case legacy = 3
    case wifi4 = 4
    case wifi5 = 5
    case wifi6 = 6
    case wifi6E = 61
    case wifi7 = 7

    public var label: String {
        switch self {
        case .legacy: "802.11a/b/g"
        case .wifi4: "Wi-Fi 4"
        case .wifi5: "Wi-Fi 5"
        case .wifi6: "Wi-Fi 6"
        case .wifi6E: "Wi-Fi 6E"
        case .wifi7: "Wi-Fi 7"
        }
    }

    /// Technické označení IEEE.
    public var ieee: String {
        switch self {
        case .legacy: "802.11a/b/g"
        case .wifi4: "802.11n"
        case .wifi5: "802.11ac"
        case .wifi6, .wifi6E: "802.11ax"
        case .wifi7: "802.11be"
        }
    }

    public static func < (lhs: WiFiStandard, rhs: WiFiStandard) -> Bool { lhs.order < rhs.order }
    private var order: Int { self == .wifi6E ? 65 : rawValue * 10 }
}

/// Hodnocení síly signálu.
public enum SignalQuality: Int, Sendable, Comparable {
    case veryWeak, weak, good, excellent

    public init(rssi: Int) {
        switch rssi {
        case (-55)...: self = .excellent
        case (-67)...: self = .good
        case (-75)...: self = .weak
        default: self = .veryWeak
        }
    }

    public var label: String {
        switch self {
        case .excellent: "výborný"
        case .good: "dobrý"
        case .weak: "slabý"
        case .veryWeak: "velmi slabý"
        }
    }

    public static func < (lhs: SignalQuality, rhs: SignalQuality) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Jedna Wi-Fi síť vysílaná konkrétním access pointem (BSSID).
public struct WiFiNetwork: Hashable, Sendable, Identifiable {
    public var id: MACAddress { bssid }
    public let bssid: MACAddress
    public let ssid: String?
    /// Síla signálu v dBm (např. -55).
    public let rssi: Int
    /// Šum v dBm (0 = neznámý).
    public let noise: Int?
    public let channel: Int?
    public let band: WiFiBand?
    /// Šířka kanálu v MHz.
    public let channelWidth: Int?
    public let security: WiFiSecurity?
    public let standard: WiFiStandard?

    public init(
        bssid: MACAddress, ssid: String?, rssi: Int, noise: Int? = nil, channel: Int?, band: WiFiBand?,
        channelWidth: Int? = nil, security: WiFiSecurity? = nil, standard: WiFiStandard? = nil
    ) {
        self.bssid = bssid
        self.ssid = ssid?.isEmpty == true ? nil : ssid
        self.rssi = rssi
        self.noise = noise
        self.channel = channel
        self.band = band
        self.channelWidth = channelWidth
        self.security = security
        self.standard = standard
    }

    public var quality: SignalQuality { SignalQuality(rssi: rssi) }

    /// Slovní hodnocení signálu.
    public var signalLabel: String { quality.label }

    /// Signál na stupnici 0–10: lineárně -90 dBm (0) až -30 dBm (10), jeden bod = 6 dBm.
    public var signalLevel: Int { Self.signalLevel(rssi: rssi) }

    public static let signalRange = -90 ... -30

    public static func signalLevel(rssi: Int) -> Int {
        let span = Double(signalRange.upperBound - signalRange.lowerBound)
        let level = (Double(rssi - signalRange.lowerBound) / span * 10).rounded()
        return Int(min(10, max(0, level)))
    }

    /// Odstup signálu od šumu v dB.
    public var snr: Int? { noise.map { rssi - $0 } }

    /// „36 · 5 GHz · 80 MHz“
    public var channelDescription: String {
        [channel.map(String.init), band?.label, channelWidth.map { "\($0) MHz" }].compactMap { $0 }.joined(separator: " · ")
    }

    /// Výrobce AP podle OUI. Virtuální AP mívají nastavený bit lokální administrace –
    /// po jeho odmaskování obvykle zbude OUI výrobce.
    public var vendor: String? {
        if let vendor = VendorDatabase.shared.vendor(for: bssid) { return vendor }
        guard bssid.isLocallyAdministered else { return nil }
        var bytes = bssid.bytes
        bytes[0] &= ~0x02
        return MACAddress(bytes: bytes).flatMap { VendorDatabase.shared.vendor(for: $0) }
    }
}

/// Wi-Fi síť (SSID) se všemi access pointy, které ji vysílají.
public struct WiFiNetworkGroup: Identifiable, Hashable, Sendable {
    /// SSID; skryté sítě mají společnou skupinu s `ssid == nil`.
    public let ssid: String?
    /// Access pointy seřazené od nejsilnějšího.
    public let accessPoints: [WiFiNetwork]

    public var id: String { ssid.map { "ssid:" + $0 } ?? "hidden" }
    public var isHidden: Bool { ssid == nil }
    public var strongest: WiFiNetwork { accessPoints[0] }
    public var bands: [WiFiBand] { Array(Set(accessPoints.compactMap(\.band))).sorted() }
    public var bssids: Set<MACAddress> { Set(accessPoints.map(\.bssid)) }

    /// Nejslabší zabezpečení napříč AP – stačí jeden otevřený AP a síť je otevřená.
    public var weakestSecurity: WiFiSecurity? {
        let all = accessPoints.compactMap(\.security)
        return all.first(where: \.isInsecure) ?? all.first(where: \.isPasswordless) ?? strongest.security
    }

    public var bestStandard: WiFiStandard? { accessPoints.compactMap(\.standard).max() }

    /// Seskupí AP podle SSID. Skupiny jsou seřazené od nejsilnějšího signálu;
    /// skupina obsahující `pinned` BSSID (připojená síť) je první.
    public static func group(_ networks: [WiFiNetwork], pinned: MACAddress? = nil) -> [WiFiNetworkGroup] {
        // Jeden BSSID může přijít dvakrát (sken + aktuální připojení) – necháme silnější.
        var unique: [MACAddress: WiFiNetwork] = [:]
        for network in networks where unique[network.bssid].map({ $0.rssi < network.rssi }) ?? true {
            unique[network.bssid] = network
        }
        let groups = Dictionary(grouping: unique.values, by: \.ssid).map { ssid, aps in
            WiFiNetworkGroup(ssid: ssid, accessPoints: aps.sorted { ($0.rssi, $0.bssid.description) > ($1.rssi, $1.bssid.description) })
        }
        return groups.sorted { a, b in
            let (aPinned, bPinned) = (pinned.map(a.bssids.contains) ?? false, pinned.map(b.bssids.contains) ?? false)
            if aPinned != bPinned { return aPinned }
            if a.strongest.rssi != b.strongest.rssi { return a.strongest.rssi > b.strongest.rssi }
            return (a.ssid ?? "\u{10FFFF}").localizedStandardCompare(b.ssid ?? "\u{10FFFF}") == .orderedAscending
        }
    }
}

/// Krátkodobá historie signálu jednotlivých AP (jen v paměti).
public struct WiFiSignalHistory: Sendable {
    public struct Sample: Hashable, Sendable {
        public let date: Date
        public let rssi: Int
    }

    public let window: TimeInterval
    private(set) var samples: [MACAddress: [Sample]] = [:]

    public init(window: TimeInterval = 600) {
        self.window = window
    }

    public mutating func record(_ networks: [WiFiNetwork], at date: Date = Date()) {
        for network in networks {
            samples[network.bssid, default: []].append(Sample(date: date, rssi: network.rssi))
        }
        let cutoff = date.addingTimeInterval(-window)
        samples = samples.compactMapValues { list in
            let kept = list.filter { $0.date >= cutoff }
            return kept.isEmpty ? nil : kept
        }
    }

    public func samples(for bssid: MACAddress) -> [Sample] {
        samples[bssid] ?? []
    }

    /// Průběh skupiny AP: v každém okamžiku nejsilnější z nich.
    public func samples(for bssids: Set<MACAddress>) -> [Sample] {
        var best: [Date: Int] = [:]
        for bssid in bssids {
            for sample in samples[bssid] ?? [] {
                best[sample.date] = max(best[sample.date] ?? .min, sample.rssi)
            }
        }
        return best.map { Sample(date: $0.key, rssi: $0.value) }.sorted { $0.date < $1.date }
    }
}

/// Čtení Wi-Fi přes CoreWLAN.
///
/// macOS vrací BSSID (a SSID) jen aplikacím s povolenými Polohovými službami –
/// bez nich jsou hodnoty `nil`. Povolení řeší aplikace (CLLocationManager).
public enum WiFiScanner {
    /// Síť, ke které je Mac právě připojený.
    public static func currentConnection() -> WiFiNetwork? {
        #if canImport(CoreWLAN)
        guard let interface = CWWiFiClient.shared().interface(),
              let bssidString = interface.bssid(), let bssid = MACAddress(bssidString)
        else { return nil }
        let channel = interface.wlanChannel()
        let noise = interface.noiseMeasurement()
        return WiFiNetwork(
            bssid: bssid,
            ssid: interface.ssid(),
            rssi: interface.rssiValue(),
            noise: noise == 0 ? nil : noise,
            channel: channel?.channelNumber,
            band: channel.flatMap { band($0.channelBand) },
            channelWidth: channel.flatMap { width($0.channelWidth) },
            security: security(interface.security()),
            standard: standard(interface.activePHYMode(), band: channel.flatMap { band($0.channelBand) })
        )
        #else
        return nil
        #endif
    }

    /// Okolní access pointy. Aktivní sken trvá pár sekund a blokuje vlákno – volat mimo main.
    public static func scanNearby() async -> [WiFiNetwork] {
        #if canImport(CoreWLAN)
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                guard let interface = CWWiFiClient.shared().interface() else {
                    continuation.resume(returning: [])
                    return
                }
                let networks = (try? interface.scanForNetworks(withName: nil)) ?? interface.cachedScanResults() ?? []
                let result = networks.compactMap(makeNetwork)
                continuation.resume(returning: result.sorted { $0.rssi > $1.rssi })
            }
        }
        #else
        return []
        #endif
    }

    #if canImport(CoreWLAN)
    private static func makeNetwork(_ network: CWNetwork) -> WiFiNetwork? {
        guard let bssidString = network.bssid, let bssid = MACAddress(bssidString) else { return nil }
        let band = network.wlanChannel.flatMap { band($0.channelBand) }
        return WiFiNetwork(
            bssid: bssid,
            ssid: network.ssid,
            rssi: network.rssiValue,
            noise: network.noiseMeasurement == 0 ? nil : network.noiseMeasurement,
            channel: network.wlanChannel?.channelNumber,
            band: band,
            channelWidth: network.wlanChannel.flatMap { width($0.channelWidth) },
            security: security(of: network),
            standard: standard(of: network, band: band)
        )
    }

    private static func band(_ band: CWChannelBand) -> WiFiBand? {
        switch band {
        case .band2GHz: .ghz2
        case .band5GHz: .ghz5
        case .band6GHz: .ghz6
        default: nil
        }
    }

    private static func width(_ width: CWChannelWidth) -> Int? {
        switch width {
        case .width20MHz: 20
        case .width40MHz: 40
        case .width80MHz: 80
        case .width160MHz: 160
        default: nil
        }
    }

    /// Od nejsilnějšího zabezpečení – AP v přechodovém režimu hlásí podporu více režimů.
    private static let securityOrder: [(CWSecurity, WiFiSecurity)] = [
        (.wpa3Enterprise, .wpa3Enterprise),
        (.wpa2Enterprise, .wpa2Enterprise), (.enterprise, .wpa2Enterprise), (.wpaEnterprise, .wpa2Enterprise),
        (.wpaEnterpriseMixed, .wpa2Enterprise),
        (.wpa3Transition, .wpa3Transition),
        (.wpa3Personal, .wpa3),
        (.wpa2Personal, .wpa2), (.personal, .wpa2), (.wpaPersonalMixed, .wpa2),
        (.wpaPersonal, .wpa),
        (.dynamicWEP, .wep), (.WEP, .wep),
        (.OWE, .owe), (.oweTransition, .owe),
        (.none, .open),
    ]

    private static func security(of network: CWNetwork) -> WiFiSecurity {
        // WPA3 SAE + WPA2 PSK zároveň = přechodový režim, i když ho AP nehlásí přímo.
        if network.supportsSecurity(.wpa3Personal), network.supportsSecurity(.wpa2Personal) { return .wpa3Transition }
        return securityOrder.first { network.supportsSecurity($0.0) }?.1 ?? .unknown
    }

    private static func security(_ security: CWSecurity) -> WiFiSecurity? {
        securityOrder.first { $0.0 == security }?.1
    }

    private static let phyOrder: [(CWPHYMode, WiFiStandard)] = [
        (.mode11be, .wifi7), (.mode11ax, .wifi6), (.mode11ac, .wifi5), (.mode11n, .wifi4),
        (.mode11g, .legacy), (.mode11a, .legacy), (.mode11b, .legacy),
    ]

    private static func standard(of network: CWNetwork, band: WiFiBand?) -> WiFiStandard? {
        let standard = phyOrder.first { network.supportsPHYMode($0.0) }?.1
        return standard.map { refine($0, band: band) }
    }

    private static func standard(_ mode: CWPHYMode, band: WiFiBand?) -> WiFiStandard? {
        (phyOrder.first { $0.0 == mode }?.1).map { refine($0, band: band) }
    }

    /// Wi-Fi 6 v pásmu 6 GHz se značí 6E.
    private static func refine(_ standard: WiFiStandard, band: WiFiBand?) -> WiFiStandard {
        standard == .wifi6 && band == .ghz6 ? .wifi6E : standard
    }
    #endif
}

/// Spárování BSSID s MAC adresou síťového prvku.
///
/// Access point vysílá pod MAC adresou svého Wi-Fi rozhraní, která se od MAC na kabelu (tu vidíme v ARP)
/// obvykle liší jen v posledních bitech (MikroTik, TP-Link: +1…+8). Virtuální AP navíc často nastaví
/// bit „lokálně administrovaná“ v prvním bajtu a extender s překladem MAC navíc překlopí jeden bit.
public enum APMatcher {
    /// Největší povolený rozdíl spodních 24 bitů.
    public static let maxDistance: UInt32 = 32

    public static func match<ID>(_ bssid: MACAddress, candidates: [(id: ID, mac: MACAddress)]) -> ID? {
        var best: (id: ID, distance: UInt32)?
        for candidate in candidates {
            guard let distance = distance(bssid, candidate.mac), distance <= maxDistance else { continue }
            if best == nil || distance < best!.distance { best = (candidate.id, distance) }
        }
        return best?.id
    }

    /// `nil` = jiný výrobce (OUI se liší i po odmaskování bitu lokální administrace).
    static func distance(_ a: MACAddress, _ b: MACAddress) -> UInt32? {
        guard a.bytes[0] & ~0x02 == b.bytes[0] & ~0x02, a.bytes[1] == b.bytes[1], a.bytes[2] == b.bytes[2] else { return nil }
        func low(_ mac: MACAddress) -> UInt32 { UInt32(mac.bytes[3]) << 16 | UInt32(mac.bytes[4]) << 8 | UInt32(mac.bytes[5]) }
        let (x, y) = (low(a), low(b))
        // Extender s překladem MAC (TP-Link) si proxy MAC odvozuje z BSSID nastavením bitu lokální
        // administrace a překlopením jednoho bitu: 30:68:93:9c:47:52 → 32:68:93:1c:47:52.
        let derived = (a.bytes[0] ^ b.bytes[0]) & 0x02 != 0 && (x ^ y).nonzeroBitCount == 1
        return derived ? 0 : (x > y ? x - y : y - x)
    }
}
