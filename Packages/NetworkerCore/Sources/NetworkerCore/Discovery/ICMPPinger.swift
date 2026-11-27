import Darwin
import Foundation

/// ICMP echo bez root práv – macOS i iOS dovolují `SOCK_DGRAM` + `IPPROTO_ICMP`.
///
/// Jeden socket obslouží celý sweep: nejdřív se rozešlou requesty (s průběžným vybíráním odpovědí),
/// pak se čeká na zbytek odpovědí do vypršení timeoutu.
public enum ICMPPinger {
    public static func ping(_ host: IPv4, timeout: Duration = .seconds(1)) async -> Duration? {
        await ping([host], timeout: timeout)[host]
    }

    /// Vrací RTT pro hosty, kteří odpověděli.
    public static func ping(_ hosts: [IPv4], timeout: Duration = .seconds(1)) async -> [IPv4: Duration] {
        guard !hosts.isEmpty else { return [:] }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: runBlocking(hosts: hosts, timeout: timeout))
            }
        }
    }

    // MARK: - Implementace

    private static func runBlocking(hosts: [IPv4], timeout: Duration) -> [IPv4: Duration] {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)
        guard fd >= 0 else { return [:] }
        defer { close(fd) }

        var bufferSize: Int32 = 256 * 1024
        setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &bufferSize, socklen_t(MemoryLayout<Int32>.size))

        let identifier = UInt16.random(in: 1...UInt16.max)
        var sentAt = [UInt64](repeating: 0, count: hosts.count)
        var results: [IPv4: Duration] = [:]
        var buffer = [UInt8](repeating: 0, count: 2048)

        func drain(waitingUntil deadline: UInt64) {
            while true {
                let now = DispatchTime.now().uptimeNanoseconds
                let remainingMs = deadline > now ? Int32((deadline - now) / 1_000_000) : 0
                var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                let ready = poll(&pfd, 1, remainingMs)
                guard ready > 0 else { return }

                var from = sockaddr_in()
                var fromLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                let received = buffer.withUnsafeMutableBytes { raw in
                    withUnsafeMutablePointer(to: &from) {
                        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                            recvfrom(fd, raw.baseAddress, raw.count, 0, $0, &fromLen)
                        }
                    }
                }
                guard received > 0 else { return }
                let receivedAt = DispatchTime.now().uptimeNanoseconds

                guard let reply = parseEchoReply(buffer, length: received), reply.identifier == identifier else { continue }
                let index = Int(reply.sequence)
                guard index < hosts.count else { continue }
                let source = IPv4(inAddr: from.sin_addr)
                guard source == hosts[index], results[source] == nil, sentAt[index] > 0 else { continue }
                results[source] = .nanoseconds(Int64(receivedAt - sentAt[index]))

                if results.count == hosts.count { return }
            }
        }

        for (index, host) in hosts.enumerated() {
            var packet = makeEchoRequest(identifier: identifier, sequence: UInt16(truncatingIfNeeded: index))
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_addr = host.inAddr

            sentAt[index] = DispatchTime.now().uptimeNanoseconds
            _ = packet.withUnsafeMutableBytes { raw in
                withUnsafePointer(to: &address) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        sendto(fd, raw.baseAddress, raw.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
            // Mezi requesty vybereme, co už dorazilo, a necháme síti chvilku dech.
            drain(waitingUntil: DispatchTime.now().uptimeNanoseconds + (hosts.count > 1 ? 1_500_000 : 0))
        }

        let timeoutNs = UInt64(timeout.components.seconds) * 1_000_000_000
            + UInt64(timeout.components.attoseconds / 1_000_000_000)
        drain(waitingUntil: DispatchTime.now().uptimeNanoseconds + timeoutNs)
        return results
    }

    private static func makeEchoRequest(identifier: UInt16, sequence: UInt16) -> [UInt8] {
        var packet: [UInt8] = [8, 0, 0, 0] // type = echo request, code = 0, checksum
        packet += [UInt8(identifier >> 8), UInt8(identifier & 0xFF)]
        packet += [UInt8(sequence >> 8), UInt8(sequence & 0xFF)]
        packet += Array("networker-ping!!".utf8)
        let sum = checksum(packet)
        packet[2] = UInt8(sum >> 8)
        packet[3] = UInt8(sum & 0xFF)
        return packet
    }

    struct EchoReply: Equatable {
        let identifier: UInt16
        let sequence: UInt16
    }

    /// macOS u DGRAM ICMP socketu vrací i IP hlavičku – pokud tam je, přeskočíme ji.
    static func parseEchoReply(_ bytes: [UInt8], length: Int) -> EchoReply? {
        var offset = 0
        if length >= 20, bytes[0] >> 4 == 4 {
            offset = Int(bytes[0] & 0x0F) * 4
        }
        guard length - offset >= 8, bytes[offset] == 0, bytes[offset + 1] == 0 else { return nil }
        let identifier = UInt16(bytes[offset + 4]) << 8 | UInt16(bytes[offset + 5])
        let sequence = UInt16(bytes[offset + 6]) << 8 | UInt16(bytes[offset + 7])
        return EchoReply(identifier: identifier, sequence: sequence)
    }

    static func checksum(_ bytes: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        var index = 0
        while index + 1 < bytes.count {
            sum += UInt32(bytes[index]) << 8 | UInt32(bytes[index + 1])
            index += 2
        }
        if index < bytes.count { sum += UInt32(bytes[index]) << 8 }
        while sum >> 16 != 0 { sum = (sum & 0xFFFF) + (sum >> 16) }
        return ~UInt16(sum)
    }
}
