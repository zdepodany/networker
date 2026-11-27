import Darwin
import Foundation

public struct ARPEntry: Hashable, Sendable {
    public let ip: IPv4
    public let mac: MACAddress
    public let interface: String
    /// Záznam patří tomuto počítači (`permanent`).
    public let isLocal: Bool
    /// Kdy jádro záznam naposledy potvrdilo (přišel od zařízení ARP paket). `nil` = trvalý záznam / neznámé.
    public var lastConfirmed: Date? = nil
    /// Kdy záznam vyprší. `nil` = trvalý záznam / neznámé.
    public var expiresAt: Date? = nil

    /// Záznam je platný a jádro ho potvrdilo nejdéle před `maxAge`.
    ///
    /// ARP cache drží záznam až 20 minut i po odchodu zařízení ze sítě, proto samotná existence
    /// záznamu o přítomnosti nic neříká. Zařízení, které v síti je, ale neodpovídá na ping, má záznam
    /// čerstvý: náš ping sweep přiměje jádro poslat mu ARP dotaz a jeho odpověď prodlouží platnost.
    public func isFresh(maxAge: TimeInterval, now: Date = .now) -> Bool {
        guard let expiresAt, let lastConfirmed else { return true }
        return expiresAt > now && now.timeIntervalSince(lastConfirmed) <= maxAge
    }
}

/// Čtení ARP cache přímo z kernelu přes `sysctl` (stejně jako `arp -an`).
///
/// Musí běžet uvnitř procesu aplikace: macOS filtruje síťová data podle oprávnění „Lokální síť“,
/// které se na spuštěné podprocesy (`/usr/sbin/arp`) nepřenáší.
/// Na iOS Apple přístup k MAC adresám neumožňuje – tam vrací prázdný výsledek.
public enum ARPTable {
    public static func read() async -> [ARPEntry] {
        #if os(macOS)
        return readSysctl()
        #else
        return []
        #endif
    }

    /// Doba platnosti ARP záznamu po potvrzení (`net.link.ether.inet.max_age`, výchozí 1200 s).
    static func kernelMaxAge() -> TimeInterval {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("net.link.ether.inet.max_age", &value, &size, nil, 0) == 0, value > 0 else { return 1200 }
        return TimeInterval(value)
    }

    #if os(macOS)
    static func readSysctl() -> [ARPEntry] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, AF_INET, NET_RT_FLAGS, RTF_LLINFO]
        var length = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &length, nil, 0) == 0, length > 0 else { return [] }
        // Tabulka se mezi voláními může zvětšit.
        length += length / 4
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &length, nil, 0) == 0 else { return [] }
        return parseRouteMessages(Array(buffer.prefix(length)), keepAlive: kernelMaxAge())
    }
    #endif

    /// Zprávy: `rt_msghdr` + `sockaddr_inarp` (IP) + `sockaddr_dl` (MAC).
    /// `rmx_expire` jádro hlásí jako kalendářní čas (sekundy od epochy) = poslední potvrzení + `keepAlive`.
    static func parseRouteMessages(_ buffer: [UInt8], keepAlive: TimeInterval = 1200) -> [ARPEntry] {
        let headerSize = MemoryLayout<rt_msghdr>.size
        let flagsOffset = MemoryLayout<rt_msghdr>.offset(of: \rt_msghdr.rtm_flags) ?? 8
        let expireOffset = (MemoryLayout<rt_msghdr>.offset(of: \rt_msghdr.rtm_rmx) ?? 0)
            + (MemoryLayout<rt_metrics>.offset(of: \rt_metrics.rmx_expire) ?? 12)
        var entries: [ARPEntry] = []
        var offset = 0

        func roundUp(_ length: Int) -> Int {
            length > 0 ? 1 + ((length - 1) | (MemoryLayout<UInt32>.size - 1)) : MemoryLayout<UInt32>.size
        }
        func readUInt16(_ at: Int) -> Int { Int(buffer[at]) | Int(buffer[at + 1]) << 8 }
        func readInt32(_ at: Int) -> Int32 {
            Int32(bitPattern: UInt32(buffer[at]) | UInt32(buffer[at + 1]) << 8 | UInt32(buffer[at + 2]) << 16 | UInt32(buffer[at + 3]) << 24)
        }

        while offset + headerSize <= buffer.count {
            let messageLength = readUInt16(offset)
            guard messageLength > 0, offset + messageLength <= buffer.count else { break }
            defer { offset += messageLength }

            let flags = readInt32(offset + flagsOffset)
            let expire = readInt32(offset + expireOffset)
            var cursor = offset + headerSize

            // sockaddr_in(arp)
            guard cursor + 8 <= offset + messageLength, buffer[cursor + 1] == UInt8(AF_INET) else { continue }
            let ip = IPv4(UInt32(buffer[cursor + 4]) << 24 | UInt32(buffer[cursor + 5]) << 16 | UInt32(buffer[cursor + 6]) << 8 | UInt32(buffer[cursor + 7]))
            cursor += roundUp(Int(buffer[cursor]))

            // sockaddr_dl
            guard cursor + 8 <= offset + messageLength, buffer[cursor + 1] == UInt8(AF_LINK) else { continue }
            let interfaceIndex = UInt32(readUInt16(cursor + 2))
            let nameLength = Int(buffer[cursor + 5])
            let addressLength = Int(buffer[cursor + 6])
            let macStart = cursor + 8 + nameLength
            guard addressLength == 6, macStart + 6 <= offset + messageLength,
                  let mac = MACAddress(bytes: Array(buffer[macStart..<(macStart + 6)])),
                  !mac.isMulticast, !mac.isBroadcast, !mac.isPrivacyPlaceholder
            else { continue }

            var nameBuffer = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
            let interface = if_indextoname(interfaceIndex, &nameBuffer) != nil
                ? String(decoding: nameBuffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                : "?"

            var entry = ARPEntry(ip: ip, mac: mac, interface: interface, isLocal: flags & RTF_LOCAL != 0)
            if expire > 0 {
                let expiresAt = Date(timeIntervalSince1970: TimeInterval(expire))
                entry.expiresAt = expiresAt
                entry.lastConfirmed = expiresAt.addingTimeInterval(-keepAlive)
            }
            entries.append(entry)
        }
        return entries
    }

    /// Parser textového výstupu `arp -an` (ponechán pro testy / ladění).
    /// Řádek vypadá např. takto: `? (192.168.1.1) at f0:9:d:5a:3c:10 on en0 ifscope [ethernet]`
    static func parse(_ output: String) -> [ARPEntry] {
        output.split(separator: "\n").compactMap { line -> ARPEntry? in
            let tokens = line.split(separator: " ")
            guard tokens.count >= 6,
                  tokens[2] == "at", tokens[4] == "on",
                  let ip = IPv4(String(tokens[1].trimmingCharacters(in: CharacterSet(charactersIn: "()")))),
                  let mac = MACAddress(String(tokens[3])),
                  !mac.isMulticast, !mac.isBroadcast
            else { return nil }
            return ARPEntry(ip: ip, mac: mac, interface: String(tokens[5]), isLocal: line.contains("permanent"))
        }
    }
}
