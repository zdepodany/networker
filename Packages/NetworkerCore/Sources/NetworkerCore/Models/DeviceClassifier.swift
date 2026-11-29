import Foundation

/// Heuristika, která z dostupných stop odhadne typ zařízení.
/// Pořadí pravidel je důležité – nejspolehlivější signály jsou nahoře.
public enum DeviceClassifier {
    public static func classify(_ host: DiscoveredHost) -> DeviceKind {
        if host.isGateway { return .router }
        if host.isExtender { return .extender }

        let types = Set(host.services.map(\.type))
        let model = (host.modelIdentifier ?? "").lowercased()
        let name = [host.hostname, host.suggestedName, host.upnp?.friendlyName].compactMap { $0?.lowercased() }.joined(separator: " ")
        let vendor = (host.vendor ?? host.upnp?.manufacturer ?? "").lowercased()
        let upnpType = (host.upnp?.deviceType ?? "").lowercased()

        // 1) Apple model identifier je nejpřesnější.
        if !model.isEmpty {
            if model.hasPrefix("appletv") { return .tv }
            if model.hasPrefix("audioaccessory") || model.hasPrefix("homepod") { return .speaker }
            if model.hasPrefix("iphone") { return .phone }
            if model.hasPrefix("ipad") { return .tablet }
            if model.hasPrefix("watch") { return .watch }
            if model.hasPrefix("mac") || model.hasPrefix("imac") { return .computer }
        }

        // Model Google zařízení (TXT `md` u `_googlecast`) – reproduktory se jinak tváří jako TV.
        let speakerModels = ["google home", "nest mini", "nest audio", "home mini", "home max", "nest wifi point"]
        if speakerModels.contains(where: model.contains) { return .speaker }

        // 1b) Kategorie HomeKit příslušenství.
        if let category = host.homeKitCategory {
            switch category {
            case 17, 18: return .camera // IP kamera, video zvonek
            case 21: return .airConditioner
            case 31, 35, 36: return .tv // televize, set-top box, streamovací stick
            case 33: return .router
            case 34: return .speaker // AV receiver
            case 16: return .extender
            case 2...30, 32: return .smartHome
            default: break
            }
        }

        // Herní konzole se ohlašují jako Spotify/DLNA přijímače – výrobce je spolehlivější než služby.
        if vendor.contains("sony interactive") || vendor.contains("nintendo") { return .gameConsole }

        // 2) Jména zařízení.
        let nameRules: [(String, DeviceKind)] = [
            ("watch", .watch), ("iphone", .phone), ("android", .phone), ("galaxy-s", .phone), ("pixel", .phone),
            ("ipad", .tablet), ("tab-", .tablet),
            ("macbook", .computer), ("imac", .computer), ("mac-mini", .computer), ("macmini", .computer), ("desktop", .computer), ("laptop", .computer),
            ("playstation", .gameConsole), ("ps5", .gameConsole), ("ps4", .gameConsole), ("xbox", .gameConsole), ("nintendo", .gameConsole),
            ("apple-tv", .tv), ("appletv", .tv), ("[tv]", .tv), ("bravia", .tv), ("chromecast", .tv),
            ("homepod", .speaker), ("sonos", .speaker), ("echo", .speaker),
            ("printer", .printer), ("tiskarna", .printer),
            ("nas", .storage), ("synology", .storage), ("diskstation", .storage),
            ("camera", .camera), ("cam-", .camera),
            ("klima", .airConditioner), ("aircon", .airConditioner), ("gree", .airConditioner), ("daikin", .airConditioner),
        ]
        for (needle, kind) in nameRules where name.contains(needle) { return kind }

        // 3) Služby.
        if types.contains("_ipp._tcp") || types.contains("_ipps._tcp") || types.contains("_printer._tcp") || types.contains("_pdl-datastream._tcp") { return .printer }
        if types.contains("_apple-mobdev2._tcp") { return .phone }
        if types.contains("_googlecast._tcp") || types.contains("_androidtvremote2._tcp") || types.contains("_amzn-wplay._tcp") { return .tv }
        if types.contains("_airplay._tcp") && types.contains("_companion-link._tcp") { return .tv }
        if types.contains("_sonos._tcp") || types.contains("_spotify-connect._tcp") || types.contains("_raop._tcp") { return .speaker }
        if types.contains("_adisk._tcp") || types.contains("_nfs._tcp") { return .storage }
        if types.contains("_hap._tcp") || types.contains("_hap._udp") || types.contains("_matter._tcp") { return .smartHome }
        if types.contains("_smb._tcp") || types.contains("_afpovertcp._tcp") || types.contains("_rfb._tcp") || types.contains("_ssh._tcp") { return .computer }
        if types.contains("_companion-link._tcp") { return .phone }

        // 4) UPnP typ.
        if upnpType.contains("mediarenderer") || upnpType.contains("tvdevice") { return .tv }
        if upnpType.contains("internetgatewaydevice") { return .router }
        if upnpType.contains("mediaserver") { return .storage }

        // 5) Výrobce.
        let vendorRules: [(String, DeviceKind)] = [
            ("microsoft", .computer),
            ("gree electric", .airConditioner), ("midea air-conditioning", .airConditioner), ("daikin", .airConditioner), ("mitsubishi electric", .airConditioner), ("carrier corporation", .airConditioner),
            ("sonos", .speaker), ("bose", .speaker),
            ("synology", .storage), ("qnap", .storage), ("western digital", .storage),
            ("hewlett", .printer), ("brother", .printer), ("canon", .printer), ("epson", .printer),
            ("espressif", .smartHome), ("tuya", .smartHome), ("shelly", .smartHome), ("philips lighting", .smartHome), ("signify", .smartHome), ("xiaomi", .smartHome),
            ("hikvision", .camera), ("ezviz", .camera), ("dahua", .camera), ("ubiquiti", .accessPoint),
            ("lg electronics", .tv), ("tcl", .tv), ("hisense", .tv), ("roku", .tv),
            ("intel", .computer), ("dell", .computer), ("lenovo", .computer), ("asustek", .computer), ("micro-star", .computer),
            // Liteon dodává Wi-Fi moduly do notebooků (Dell, HP, Acer, Lenovo).
            ("liteon", .computer), ("lite-on", .computer),
            ("tp-link", .accessPoint), ("netgear", .accessPoint), ("mikrotik", .accessPoint), ("routerboard", .accessPoint), ("zyxel", .accessPoint),
        ]
        for (needle, kind) in vendorRules where vendor.contains(needle) { return kind }

        // Samsung vyrábí od telefonů po pračky – bez dalších stop raději necháme neznámé.
        return .unknown
    }
}
