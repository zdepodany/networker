import Foundation
import Network
import os

/// Stav PlayStation konzole z odpovědi na Device Discovery Protocol (DDP) Remote Play.
public struct PlayStationStatus: Hashable, Sendable {
    /// `620 Server Standby` = klidový režim, `200 Ok` = zapnutá.
    public var isStandby: Bool
    /// `PS5` / `PS4`.
    public var hostType: String?
    /// Jméno konzole z nastavení (`PS5-123`).
    public var hostName: String?
    /// Verze systémového softwaru tak, jak ji konzole posílá (formát zatím neověřený, např. `07020001`).
    public var systemVersion: String?
}

/// Dotaz DDP (Remote Play discovery) na konkrétní IP. Konzole odpovídá i v klidovém režimu,
/// pokud má zapnuté „Zůstat připojeno k internetu“ – na ping v klidu nereaguje.
public enum PlayStationDiscovery {
    /// PS5 poslouchá na 9302, PS4 na 987.
    static let ports: [UInt16] = [9302, 987]
    static let request = "SRCH * HTTP/1.1\ndevice-discovery-protocol-version:00030010\n"
    static let logger = Logger(subsystem: "dev.networker.mac", category: "PlayStation")

    /// Výrobce podle MAC, kterému má smysl dotaz posílat.
    public static func isCandidate(vendor: String?) -> Bool {
        vendor?.lowercased().contains("sony interactive") == true
    }

    public static func probe(_ ip: IPv4, timeout: Duration = .seconds(1.5)) async -> PlayStationStatus? {
        await withTaskGroup(of: PlayStationStatus?.self) { group in
            for port in ports {
                group.addTask {
                    guard let response = await DDPProbe.send(request, to: ip, port: port, timeout: timeout) else { return nil }
                    logger.debug("DDP \(ip.description, privacy: .public):\(port, privacy: .public) → \(response, privacy: .public)")
                    return parse(response)
                }
            }
            for await status in group {
                if let status {
                    group.cancelAll()
                    return status
                }
            }
            return nil
        }
    }

    /// Odpověď ve stylu HTTP: stavový řádek a pak řádky `klíč:hodnota`.
    static func parse(_ response: String) -> PlayStationStatus? {
        let lines = response.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let statusLine = lines.first, statusLine.hasPrefix("HTTP/") else { return nil }
        let code = statusLine.split(separator: " ").dropFirst().first.flatMap { Int($0) }
        guard let code, code == 200 || code == 620 else { return nil }
        var fields: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if !value.isEmpty { fields[key] = value }
        }
        return PlayStationStatus(
            isStandby: code == 620,
            hostType: fields["host-type"],
            hostName: fields["host-name"],
            systemVersion: fields["system-version"]
        )
    }
}

/// Jeden UDP dotaz s čekáním na první odpověď. Stav se mění jen na sériové frontě.
private final class DDPProbe: @unchecked Sendable {
    private let connection: NWConnection
    private let payload: Data
    private let timeout: Duration
    private let queue = DispatchQueue(label: "networker.ddp-probe")
    private var completion: ((String?) -> Void)?

    static func send(_ payload: String, to ip: IPv4, port: UInt16, timeout: Duration) async -> String? {
        await withCheckedContinuation { continuation in
            DDPProbe(ip: ip, port: port, payload: Data(payload.utf8), timeout: timeout) {
                continuation.resume(returning: $0)
            }.start()
        }
    }

    private init(ip: IPv4, port: UInt16, payload: Data, timeout: Duration, completion: @escaping (String?) -> Void) {
        connection = NWConnection(host: NWEndpoint.Host(ip.description), port: NWEndpoint.Port(rawValue: port)!, using: .udp)
        self.payload = payload
        self.timeout = timeout
        self.completion = completion
    }

    private func start() {
        connection.stateUpdateHandler = { [self] state in
            switch state {
            case .ready:
                connection.send(content: payload, completion: .contentProcessed { [self] error in
                    if error != nil { finish(nil) } else { receive() }
                })
            case .failed, .cancelled:
                finish(nil)
            default:
                break
            }
        }
        queue.asyncAfter(deadline: .now() + timeout.milliseconds / 1000) { [self] in finish(nil) }
        connection.start(queue: queue)
    }

    private func receive() {
        connection.receiveMessage { [self] data, _, _, _ in
            finish(data.map { String(decoding: $0, as: UTF8.self) })
        }
    }

    private func finish(_ response: String?) {
        guard let completion else { return }
        self.completion = nil
        connection.cancel()
        completion(response)
    }
}
