import Darwin
import Foundation

/// Informace z UPnP/SSDP – televize, konzole, NAS, routery a chytré reproduktory se tu často představí.
public struct UPnPInfo: Hashable, Sendable, Codable {
    public var server: String?
    public var friendlyName: String?
    public var manufacturer: String?
    public var modelName: String?
    public var deviceType: String?
}

public enum SSDPDiscovery {
    public static func discover(duration: Duration = .seconds(3)) async -> [IPv4: UPnPInfo] {
        let responses = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: search(seconds: Double(duration.components.seconds)))
            }
        }

        // Pro každé zařízení stáhneme popis (description.xml) – stačí jeden LOCATION na IP.
        return await withTaskGroup(of: (IPv4, UPnPInfo).self) { group in
            for (ip, response) in responses {
                group.addTask {
                    var info = UPnPInfo(server: response.server)
                    if let location = response.location, let url = URL(string: location),
                       url.scheme == "http", url.host == ip.description,
                       let description = await fetchDescription(url) {
                        info.friendlyName = description.friendlyName
                        info.manufacturer = description.manufacturer
                        info.modelName = description.modelName
                        info.deviceType = description.deviceType
                    }
                    return (ip, info)
                }
            }
            var result: [IPv4: UPnPInfo] = [:]
            for await (ip, info) in group { result[ip] = info }
            return result
        }
    }

    struct Response {
        var location: String?
        var server: String?
    }

    private static func search(seconds: Double) -> [IPv4: Response] {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return [:] }
        defer { close(fd) }

        var ttl: UInt8 = 2
        setsockopt(fd, IPPROTO_IP, IP_MULTICAST_TTL, &ttl, socklen_t(MemoryLayout<UInt8>.size))

        var destination = sockaddr_in()
        destination.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        destination.sin_family = sa_family_t(AF_INET)
        destination.sin_port = UInt16(1900).bigEndian
        destination.sin_addr = IPv4("239.255.255.250")!.inAddr

        let message = Array("""
        M-SEARCH * HTTP/1.1\r
        HOST: 239.255.255.250:1900\r
        MAN: "ssdp:discover"\r
        MX: 2\r
        ST: ssdp:all\r
        \r

        """.utf8)

        // UDP se může ztratit, pošleme dvakrát.
        for _ in 0..<2 {
            _ = message.withUnsafeBytes { raw in
                withUnsafePointer(to: &destination) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        sendto(fd, raw.baseAddress, raw.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
            usleep(100_000)
        }

        var responses: [IPv4: Response] = [:]
        var buffer = [UInt8](repeating: 0, count: 4096)
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let remaining = Int32(max(0, deadline.timeIntervalSinceNow) * 1000)
            guard poll(&pfd, 1, remaining) > 0 else { break }

            var from = sockaddr_in()
            var fromLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let count = buffer.withUnsafeMutableBytes { raw in
                withUnsafeMutablePointer(to: &from) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        recvfrom(fd, raw.baseAddress, raw.count, 0, $0, &fromLen)
                    }
                }
            }
            guard count > 0 else { continue }
            let ip = IPv4(inAddr: from.sin_addr)
            let headers = parseHeaders(String(decoding: buffer[0..<count], as: UTF8.self))
            var response = responses[ip] ?? Response()
            // Preferujeme LOCATION root zařízení, ale vezmeme první, co přijde.
            response.location = response.location ?? headers["location"]
            response.server = response.server ?? headers["server"]
            responses[ip] = response
        }
        return responses
    }

    static func parseHeaders(_ text: String) -> [String: String] {
        var headers: [String: String] = [:]
        for line in text.components(separatedBy: "\r\n").dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if !value.isEmpty { headers[key] = value }
        }
        return headers
    }

    private static func fetchDescription(_ url: URL) async -> UPnPInfo? {
        var request = URLRequest(url: url, timeoutInterval: 2)
        request.setValue("Networker/1.0 UPnP/1.1", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return nil }
        return parseDescription(String(decoding: data, as: UTF8.self))
    }

    static func parseDescription(_ xml: String) -> UPnPInfo {
        func value(_ tag: String) -> String? {
            guard let start = xml.range(of: "<\(tag)>"),
                  let end = xml.range(of: "</\(tag)>", range: start.upperBound..<xml.endIndex)
            else { return nil }
            let text = xml[start.upperBound..<end.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
        return UPnPInfo(
            friendlyName: value("friendlyName"),
            manufacturer: value("manufacturer"),
            modelName: value("modelName"),
            deviceType: value("deviceType")
        )
    }
}
