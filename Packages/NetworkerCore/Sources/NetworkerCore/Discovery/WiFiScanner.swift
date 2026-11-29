import Foundation
#if canImport(CoreWLAN)
import CoreWLAN
#endif

/// Jedna Wi-Fi síť vysílaná konkrétním access pointem (BSSID).
public struct WiFiNetwork: Hashable, Sendable, Identifiable {
    public var id: MACAddress { bssid }
    public let bssid: MACAddress
    public let ssid: String?
    /// Síla signálu v dBm (např. -55).
    public let rssi: Int
    public let channel: Int?
    public let band: String?

    public init(bssid: MACAddress, ssid: String?, rssi: Int, channel: Int?, band: String?) {
        self.bssid = bssid
        self.ssid = ssid
        self.rssi = rssi
        self.channel = channel
        self.band = band
    }

    /// Slovní hodnocení signálu.
    public var signalLabel: String {
        switch rssi {
        case (-55)...: "výborný"
        case (-67)...: "dobrý"
        case (-75)...: "slabý"
        default: "velmi slabý"
        }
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
        return WiFiNetwork(
            bssid: bssid,
            ssid: interface.ssid(),
            rssi: interface.rssiValue(),
            channel: interface.wlanChannel()?.channelNumber,
            band: interface.wlanChannel().map { bandLabel($0.channelBand) }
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
                let result = networks.compactMap { network -> WiFiNetwork? in
                    guard let bssidString = network.bssid, let bssid = MACAddress(bssidString) else { return nil }
                    return WiFiNetwork(
                        bssid: bssid,
                        ssid: network.ssid,
                        rssi: network.rssiValue,
                        channel: network.wlanChannel?.channelNumber,
                        band: network.wlanChannel.map { bandLabel($0.channelBand) }
                    )
                }
                continuation.resume(returning: result.sorted { $0.rssi > $1.rssi })
            }
        }
        #else
        return []
        #endif
    }

    #if canImport(CoreWLAN)
    private static func bandLabel(_ band: CWChannelBand) -> String {
        switch band {
        case .band2GHz: "2,4 GHz"
        case .band5GHz: "5 GHz"
        case .band6GHz: "6 GHz"
        default: "?"
        }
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
