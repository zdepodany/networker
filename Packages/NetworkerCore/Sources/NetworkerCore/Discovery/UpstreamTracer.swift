import Foundation

/// Nadřazené routery mezi naší bránou a internetem (např. router poskytovatele nebo hlavní firemní router).
///
/// Používá systémový `traceroute` – ICMP „time exceeded“ odpovědi bez root práv jinak nepřečteme.
public enum UpstreamTracer {
    /// Privátní hopy za bránou, dokud trasa nevyjde do internetu.
    public static func trace(gateway: IPv4, target: String = "1.1.1.1") async -> [IPv4] {
        #if os(macOS)
        guard let output = try? await Shell.run("/usr/sbin/traceroute", ["-n", "-m", "6", "-w", "1", "-q", "1", target], timeout: 12) else { return [] }
        return upstreamHops(from: parse(output), gateway: gateway)
        #else
        return []
        #endif
    }

    /// Řádky ve tvaru ` 2  10.240.240.1  4.322 ms` nebo ` 6  *`.
    static func parse(_ output: String) -> [IPv4?] {
        output.split(separator: "\n").compactMap { line -> IPv4?? in
            let tokens = line.split(separator: " ")
            guard tokens.count >= 2, Int(tokens[0]) != nil else { return nil }
            return .some(IPv4(String(tokens[1])))
        }
    }

    static func upstreamHops(from hops: [IPv4?], gateway: IPv4) -> [IPv4] {
        var result: [IPv4] = []
        var pastGateway = false
        for hop in hops {
            guard let hop else {
                // Neodpovídající hop – dokud jsme v privátní části, přeskočíme ho.
                continue
            }
            if !pastGateway {
                if hop == gateway { pastGateway = true }
                continue
            }
            guard hop.isPrivate else { break }
            if !result.contains(hop) { result.append(hop) }
        }
        return result
    }
}
