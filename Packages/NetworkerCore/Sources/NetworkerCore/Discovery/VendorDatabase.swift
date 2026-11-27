import Foundation

/// Výrobce podle prefixu MAC adresy. `oui.tsv` obsahuje registry IEEE MA-L (24 bit),
/// MA-M (28 bit) a MA-S/IAB (36 bit) – generuje ho `scripts/update_device_data.py`.
public final class VendorDatabase: Sendable {
    public static let shared = VendorDatabase()

    private let vendors: [String: String]

    private init() {
        guard let url = Bundle.module.url(forResource: "oui", withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else {
            vendors = [:]
            return
        }
        var map: [String: String] = [:]
        map.reserveCapacity(60_000)
        for line in text.split(separator: "\n") {
            guard let tab = line.firstIndex(of: "\t") else { continue }
            map[String(line[..<tab])] = String(line[line.index(after: tab)...])
        }
        vendors = map
    }

    public func vendor(for mac: MACAddress) -> String? {
        guard !mac.isLocallyAdministered else { return nil }
        // Nejdelší shoda vyhrává: bloky MA-S/MA-M leží uvnitř MA-L bloků registrovaných IEEE.
        let hex = mac.hexString
        for length in [9, 7, 6] {
            if let name = vendors[String(hex.prefix(length))] { return Self.prettify(name) }
        }
        return nil
    }

    /// „Apple, Inc.“ → „Apple“, „Samsung Electronics Co.,Ltd“ → „Samsung Electronics“ …
    static func prettify(_ name: String) -> String {
        var result = name
        let suffixes = [
            ", Inc.", " Inc.", " Inc", ",Inc.", " Co.,Ltd", " Co., Ltd.", " Co.,Ltd.", " Co., Ltd", " Ltd.", " Ltd",
            " Corporation", " Corp.", " Systems Inc", " GmbH", " LLC", " S.A.", " AG", " B.V.", " Limited",
        ]
        var changed = true
        while changed {
            changed = false
            for suffix in suffixes where result.hasSuffix(suffix) {
                result = String(result.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces.union(.init(charactersIn: ",")))
                changed = true
            }
        }
        return result
    }
}
