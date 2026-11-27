import Foundation

/// Údaje z commissionable záznamu `_matterc._udp`. Zařízení ho vysílá jen v režimu párování
/// (nové zařízení, nebo „Zapnout režim párování“ pro sdílení do dalšího ekosystému).
public struct MatterCommissionable: Hashable, Sendable {
    public var vendorID: Int?
    public var productID: Int?
    /// Matter device type ID (`DT`), např. 21 = kontaktní senzor.
    public var deviceType: Int?
    /// Jméno, které zařízení samo hlásí (`DN`) – volitelné, většina zařízení ho nevyplňuje.
    public var deviceName: String?

    public init(vendorID: Int? = nil, productID: Int? = nil, deviceType: Int? = nil, deviceName: String? = nil) {
        self.vendorID = vendorID
        self.productID = productID
        self.deviceType = deviceType
        self.deviceName = deviceName
    }

    /// TXT: `VP=4447+8194` (vendor+product, desítkově, product volitelný), `DT=21`, `DN=…`.
    public init?(txt: [String: String]) {
        if let vp = txt["VP"] {
            let parts = vp.split(separator: "+")
            vendorID = parts.first.flatMap { Int($0) }
            productID = parts.count > 1 ? Int(parts[1]) : nil
        }
        deviceType = txt["DT"].flatMap { Int($0) }
        let name = txt["DN"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        deviceName = name?.isEmpty == false ? name : nil
        if vendorID == nil, deviceType == nil, deviceName == nil { return nil }
    }
}

/// Výrobci a produkty Matter z CSA Distributed Compliance Ledger.
/// Data v `matter-vendors.tsv` a `matter-products.tsv` generuje `scripts/update_device_data.py`.
public final class MatterRegistry: Sendable {
    public static let shared = MatterRegistry()

    public struct Product: Sendable, Hashable {
        public let name: String
        public let deviceType: Int?
    }

    private let vendors: [Int: String]
    private let products: [String: Product]

    private init() {
        var vendors: [Int: String] = [:]
        for columns in Self.rows("matter-vendors") where columns.count >= 2 {
            if let vid = Int(columns[0]) { vendors[vid] = columns[1] }
        }
        var products: [String: Product] = [:]
        for columns in Self.rows("matter-products") where columns.count >= 2 {
            let deviceType = columns.count > 2 ? Int(columns[2]).flatMap { $0 == 0 ? nil : $0 } : nil
            products[columns[0]] = Product(name: columns[1], deviceType: deviceType)
        }
        self.vendors = vendors
        self.products = products
    }

    private static func rows(_ resource: String) -> [[String]] {
        guard let url = Bundle.module.url(forResource: resource, withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return [] }
        return text.split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
    }

    public func vendor(_ vendorID: Int) -> String? { vendors[vendorID] }

    public func product(vendorID: Int, productID: Int) -> Product? { products["\(vendorID):\(productID)"] }

    // MARK: - Typy zařízení (Matter Device Library)

    /// Český název typu zařízení podle Matter device type ID.
    public static func deviceTypeName(_ id: Int) -> String? {
        switch id {
        case 0x000A: "Zámek dveří"
        case 0x000B: "Ovladač zámku"
        case 0x000E: "Most (bridge)"
        case 0x000F: "Tlačítko"
        case 0x0015: "Kontaktní senzor"
        case 0x0022: "Reproduktor"
        case 0x0023, 0x0028: "Přehrávač videa"
        case 0x002B: "Ventilátor"
        case 0x002C: "Senzor kvality vzduchu"
        case 0x002D: "Čistička vzduchu"
        case 0x0041: "Detektor zamrznutí"
        case 0x0042: "Ventil"
        case 0x0043: "Detektor úniku vody"
        case 0x0044: "Senzor deště"
        case 0x0070: "Lednice"
        case 0x0072: "Klimatizace"
        case 0x0073: "Pračka"
        case 0x0074: "Robotický vysavač"
        case 0x0075: "Myčka"
        case 0x0076: "Detektor kouře a CO"
        case 0x0077: "Teplotně řízená skříň"
        case 0x0079: "Mikrovlnná trouba"
        case 0x007B: "Trouba"
        case 0x007C: "Sušička"
        case 0x0100: "Světlo"
        case 0x0101: "Stmívatelné světlo"
        case 0x010C: "Světlo s teplotou barvy"
        case 0x010D: "Barevné světlo"
        case 0x010A: "Zásuvka"
        case 0x010B: "Stmívatelná zásuvka"
        case 0x0103: "Vypínač"
        case 0x0104: "Stmívač"
        case 0x0105: "Barevný stmívač"
        case 0x0106: "Senzor osvětlení"
        case 0x0107: "Senzor přítomnosti"
        case 0x0202: "Žaluzie"
        case 0x0203: "Ovladač žaluzií"
        case 0x0301: "Termostat"
        case 0x0302: "Teplotní senzor"
        case 0x0303: "Čerpadlo"
        case 0x0305: "Senzor tlaku"
        case 0x0306: "Senzor průtoku"
        case 0x0307: "Senzor vlhkosti"
        case 0x050C: "Nabíječka elektromobilu"
        case 0x050D: "Řízení spotřeby"
        case 0x0510: "Měření elektřiny"
        case 0x0840: "Řídicí most"
        default: nil
        }
    }

    /// Typ zařízení v Networkeru podle Matter device type – `nil` = nic konkrétnějšího než chytrá domácnost.
    public static func kind(forDeviceType id: Int) -> DeviceKind? {
        switch id {
        case 0x0022: .speaker
        case 0x0023, 0x0028: .tv
        case 0x0072: .airConditioner
        default: nil
        }
    }
}
