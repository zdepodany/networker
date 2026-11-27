import Foundation

/// Lehká IPv4 adresa uložená v host byte order – snadno se řadí a iteruje.
public struct IPv4: Hashable, Comparable, Sendable, Codable, CustomStringConvertible {
    public let value: UInt32

    public init(_ value: UInt32) {
        self.value = value
    }

    public init?(_ string: String) {
        let parts = string.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var result: UInt32 = 0
        for part in parts {
            guard let octet = UInt8(part) else { return nil }
            result = result << 8 | UInt32(octet)
        }
        value = result
    }

    /// Z `in_addr` (network byte order).
    public init(inAddr: in_addr) {
        value = UInt32(bigEndian: inAddr.s_addr)
    }

    public var inAddr: in_addr {
        in_addr(s_addr: value.bigEndian)
    }

    public var octets: [UInt8] {
        [UInt8(value >> 24 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
    }

    public var description: String {
        octets.map(String.init).joined(separator: ".")
    }

    public var lastOctet: UInt8 { UInt8(value & 0xFF) }

    /// Privátní (RFC 1918) nebo CGNAT (100.64.0.0/10) adresa – nesměrovatelná v internetu.
    public var isPrivate: Bool {
        value >> 24 == 10
            || value >> 20 == 0xAC1        // 172.16.0.0/12
            || value >> 16 == 0xC0A8       // 192.168.0.0/16
            || value >> 22 == 0x191        // 100.64.0.0/10
    }

    public static func < (lhs: IPv4, rhs: IPv4) -> Bool { lhs.value < rhs.value }
}

/// IPv4 podsíť (adresa + maska).
public struct IPv4Subnet: Hashable, Sendable, CustomStringConvertible {
    public let network: IPv4
    public let mask: IPv4

    public init(address: IPv4, mask: IPv4) {
        self.network = IPv4(address.value & mask.value)
        self.mask = mask
    }

    public var prefixLength: Int { mask.value.nonzeroBitCount }

    public var broadcast: IPv4 { IPv4(network.value | ~mask.value) }

    public func contains(_ ip: IPv4) -> Bool {
        ip.value & mask.value == network.value
    }

    /// Všechny použitelné adresy hostů. Pro bezpečnost omezeno na max. /22 (1022 hostů).
    public func hosts(limit: Int = 1022) -> [IPv4] {
        guard prefixLength < 31 else { return [network] }
        let first = network.value + 1
        let last = broadcast.value - 1
        guard last >= first else { return [] }
        let count = min(Int(last - first) + 1, limit)
        return (0..<count).map { IPv4(first + UInt32($0)) }
    }

    public var description: String { "\(network)/\(prefixLength)" }
}
