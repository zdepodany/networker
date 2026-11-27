import Darwin
import Foundation

/// Informace o síti, ve které se právě nachází tento počítač.
public struct LocalNetworkInfo: Hashable, Sendable {
    public let interface: String
    public let address: IPv4
    public let subnet: IPv4Subnet
    public let gateway: IPv4?
}

public enum LocalNetwork {
    /// Primární IPv4 rozhraní (podle výchozí brány, jinak první aktivní en*).
    public static func current() async -> LocalNetworkInfo? {
        let route = await defaultRoute()
        let interfaces = ipv4Interfaces()
        let chosen = interfaces.first { $0.name == route?.interface }
            ?? interfaces.first { $0.name.hasPrefix("en") }
            ?? interfaces.first
        guard let chosen else { return nil }
        return LocalNetworkInfo(
            interface: chosen.name,
            address: chosen.address,
            subnet: IPv4Subnet(address: chosen.address, mask: chosen.mask),
            gateway: route?.gateway
        )
    }

    struct Interface {
        let name: String
        let address: IPv4
        let mask: IPv4
    }

    static func ipv4Interfaces() -> [Interface] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }

        var result: [Interface] = []
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            let flags = Int32(entry.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0,
                  let addr = entry.ifa_addr, addr.pointee.sa_family == sa_family_t(AF_INET),
                  let netmask = entry.ifa_netmask
            else { continue }
            let name = String(cString: entry.ifa_name)
            // Ignorujeme VPN/tunely a virtuální rozhraní – chceme fyzickou LAN.
            guard !name.hasPrefix("utun"), !name.hasPrefix("bridge"), !name.hasPrefix("awdl"), !name.hasPrefix("llw") else { continue }
            let ip = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { IPv4(inAddr: $0.pointee.sin_addr) }
            let mask = netmask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { IPv4(inAddr: $0.pointee.sin_addr) }
            // Link-local (169.254.x.x) není skutečná síť.
            guard ip.octets[0] != 169 || ip.octets[1] != 254 else { continue }
            result.append(Interface(name: name, address: ip, mask: mask))
        }
        return result
    }

    /// Hardwarová adresa rozhraní (AF_LINK záznam z getifaddrs).
    public static func macAddress(of interfaceName: String) -> MACAddress? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard let addr = entry.ifa_addr, addr.pointee.sa_family == sa_family_t(AF_LINK),
                  String(cString: entry.ifa_name) == interfaceName
            else { continue }
            return addr.withMemoryRebound(to: sockaddr_dl.self, capacity: 1) { dl -> MACAddress? in
                let nameLength = Int(dl.pointee.sdl_nlen)
                guard dl.pointee.sdl_alen == 6 else { return nil }
                // sdl_data začíná na offsetu 8: nejdřív jméno rozhraní, za ním adresa.
                let base = UnsafeRawPointer(dl).advanced(by: 8 + nameLength)
                let mac = MACAddress(bytes: (0..<6).map { base.load(fromByteOffset: $0, as: UInt8.self) })
                return mac?.isPrivacyPlaceholder == true ? nil : mac
            }
        }
        return nil
    }

    static func defaultRoute() async -> (gateway: IPv4?, interface: String?)? {
        #if os(macOS)
        guard let output = try? await Shell.run("/sbin/route", ["-n", "get", "default"]) else { return nil }
        return parseRoute(output)
        #else
        return nil
        #endif
    }

    static func parseRoute(_ output: String) -> (gateway: IPv4?, interface: String?) {
        var gateway: IPv4?
        var interface: String?
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            switch parts[0] {
            case "gateway": gateway = IPv4(parts[1])
            case "interface": interface = parts[1]
            default: break
            }
        }
        return (gateway, interface)
    }
}
