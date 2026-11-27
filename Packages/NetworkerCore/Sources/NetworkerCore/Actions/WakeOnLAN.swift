import Darwin
import Foundation

/// Probuzení zařízení přes síť (Wake-on-LAN „magic packet“).
///
/// Paket je 6× `FF` a 16× MAC adresa cílového zařízení. Posílá se UDP broadcastem, protože spící
/// zařízení nemá v ARP tabulce routeru platný záznam a unicast by k němu nedošel. Odpověď nepřichází –
/// jestli se zařízení probudilo, ukáže až další sken.
public enum WakeOnLAN {
    public enum Failure: Error, LocalizedError {
        case socket(Int32)
        case send(Int32)

        public var errorDescription: String? {
            switch self {
            case let .socket(code): "Nepodařilo se otevřít UDP socket (\(String(cString: strerror(code))))."
            case let .send(code): "Paket se nepodařilo odeslat (\(String(cString: strerror(code))))."
            }
        }
    }

    /// Porty, na kterých síťové karty magic packet obvykle očekávají (9 = discard, 7 = echo).
    static let ports: [UInt16] = [9, 7]

    public static func magicPacket(for mac: MACAddress) -> [UInt8] {
        [UInt8](repeating: 0xFF, count: 6) + Array([[UInt8]](repeating: mac.bytes, count: 16).joined())
    }

    /// Cíle: broadcast podsítě (spolehlivě odchází správným rozhraním) a obecný broadcast jako záloha.
    static func destinations(subnet: IPv4Subnet?) -> [IPv4] {
        var result: [IPv4] = []
        if let subnet, subnet.prefixLength < 31 { result.append(subnet.broadcast) }
        let limited = IPv4(0xFFFF_FFFF)
        if !result.contains(limited) { result.append(limited) }
        return result
    }

    /// Odešle magic packet na všechny cíle a porty, každý třikrát (UDP se může ztratit).
    /// Uspěje, pokud odešel aspoň jeden paket.
    public static func wake(_ mac: MACAddress, subnet: IPv4Subnet?) throws {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { throw Failure.socket(errno) }
        defer { close(fd) }

        var enable: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &enable, socklen_t(MemoryLayout<Int32>.size))

        let packet = magicPacket(for: mac)
        var sent = 0
        var lastError: Int32 = 0
        for attempt in 0..<3 {
            if attempt > 0 { usleep(50_000) }
            for ip in destinations(subnet: subnet) {
                for port in ports {
                    var destination = sockaddr_in()
                    destination.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                    destination.sin_family = sa_family_t(AF_INET)
                    destination.sin_port = port.bigEndian
                    destination.sin_addr = ip.inAddr
                    let result = packet.withUnsafeBytes { raw in
                        withUnsafePointer(to: &destination) {
                            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                                sendto(fd, raw.baseAddress, raw.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                            }
                        }
                    }
                    if result == packet.count { sent += 1 } else { lastError = errno }
                }
            }
        }
        if sent == 0 { throw Failure.send(lastError) }
    }
}
