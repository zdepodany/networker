import Foundation

/// Překlad Apple model identifieru na marketingový název (`MacBookPro18,3` → „MacBook Pro (14-inch, 2021)“).
/// Data v `apple-models.tsv` generuje `scripts/update_device_data.py`.
public final class AppleModels: Sendable {
    public static let shared = AppleModels()

    private let names: [String: String]

    private init() {
        guard let url = Bundle.module.url(forResource: "apple-models", withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else {
            names = [:]
            return
        }
        var map: [String: String] = [:]
        for line in text.split(separator: "\n") {
            guard let tab = line.firstIndex(of: "\t") else { continue }
            map[String(line[..<tab]).lowercased()] = String(line[line.index(after: tab)...])
        }
        names = map
    }

    public func name(for identifier: String) -> String? {
        names[identifier.trimmingCharacters(in: .whitespaces).lowercased()]
    }
}
