import Foundation

/// MAC adresa normalizovaná do tvaru `aa:bb:cc:dd:ee:ff`.
public struct MACAddress: Hashable, Sendable, Codable, CustomStringConvertible {
    public let bytes: [UInt8]

    public init?(bytes: [UInt8]) {
        guard bytes.count == 6 else { return nil }
        self.bytes = bytes
    }

    /// Přijímá i zkrácené zápisy z `arp` (např. `f0:9:d:5a:3c:10`) a pomlčky.
    public init?(_ string: String) {
        let parts = string.split(whereSeparator: { $0 == ":" || $0 == "-" })
        guard parts.count == 6 else { return nil }
        var result: [UInt8] = []
        for part in parts {
            guard part.count <= 2, let byte = UInt8(part, radix: 16) else { return nil }
            result.append(byte)
        }
        self.bytes = result
    }

    public var description: String {
        bytes.map { String(format: "%02x", $0) }.joined(separator: ":")
    }

    /// Prvních 24 bitů jako hex bez oddělovačů (klíč do OUI databáze).
    public var ouiPrefix: String {
        bytes.prefix(3).map { String(format: "%02X", $0) }.joined()
    }

    /// Celá adresa jako hex bez oddělovačů, velkými písmeny (`C4F7C16D197B`).
    public var hexString: String {
        bytes.map { String(format: "%02X", $0) }.joined()
    }

    /// Lokálně administrovaná adresa – typicky „soukromá Wi-Fi adresa“ (iOS, macOS, Android).
    public var isLocallyAdministered: Bool { bytes[0] & 0x02 != 0 }

    public var isMulticast: Bool { bytes[0] & 0x01 != 0 }

    public var isBroadcast: Bool { bytes.allSatisfy { $0 == 0xFF } }

    /// `02:00:00:00:00:00` – zástupná hodnota, kterou systém vrací místo skutečné MAC,
    /// když aplikace nemá oprávnění (iOS, macOS 27 bez Network Topology Observation).
    public var isPrivacyPlaceholder: Bool { bytes == [0x02, 0, 0, 0, 0, 0] }
}
