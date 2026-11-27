import Foundation

/// Výrobce podle OUI prefixu MAC adresy (IEEE MA-L registr, přibalený v `oui.tsv`).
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
        map.reserveCapacity(41_000)
        for line in text.split(separator: "\n") {
            guard let tab = line.firstIndex(of: "\t") else { continue }
            map[String(line[..<tab])] = String(line[line.index(after: tab)...])
        }
        vendors = map
    }

    public func vendor(for mac: MACAddress) -> String? {
        guard !mac.isLocallyAdministered else { return nil }
        return vendors[mac.ouiPrefix].map(Self.prettify)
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
