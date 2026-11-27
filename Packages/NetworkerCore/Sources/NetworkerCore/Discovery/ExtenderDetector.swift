import Foundation
import Network

/// Rozpoznání Wi-Fi extenderů (repeaterů) podle jejich webového rozhraní.
///
/// Extendery dělají překlad MAC adres: zařízení připojená přes ně vidíme pod MAC adresou extenderu.
/// Bez rozpoznání by se extender a všechna zařízení za ním slila do jednoho záznamu.
public enum ExtenderDetector {
    /// Výrazy, které se objevují ve webovém rozhraní extenderů (TP-Link RE, Mercusys, Netgear EX, …).
    static let markers = ["repeater", "extender"]

    public static func isExtender(_ ip: IPv4, timeout: Duration = .seconds(2)) async -> Bool {
        guard let page = await fetchRootPage(ip, timeout: timeout) else { return false }
        return looksLikeExtender(page)
    }

    static func looksLikeExtender(_ page: String) -> Bool {
        let lowered = page.lowercased()
        return markers.contains { lowered.contains($0) }
    }

    /// `GET /` přes holé TCP – bez URLSession, takže nevadí ATS ani přesměrování na HTTPS.
    /// Vrací hlavičky i začátek těla (max. 64 kB).
    static func fetchRootPage(_ ip: IPv4, timeout: Duration) async -> String? {
        await withCheckedContinuation { continuation in
            RootPageProbe(ip: ip, timeout: timeout) { continuation.resume(returning: $0) }.start()
        }
    }
}

/// Jedna HTTP sonda. Veškerý stav se mění jen na její sériové frontě.
private final class RootPageProbe: @unchecked Sendable {
    private let ip: IPv4
    private let timeout: Duration
    private let completion: (String?) -> Void
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "networker.extender-probe")
    private let limit = 64 * 1024
    private var received = Data()
    private var finished = false

    init(ip: IPv4, timeout: Duration, completion: @escaping (String?) -> Void) {
        self.ip = ip
        self.timeout = timeout
        self.completion = completion
        connection = NWConnection(host: NWEndpoint.Host(ip.description), port: 80, using: .tcp)
    }

    func start() {
        connection.stateUpdateHandler = { [self] state in
            switch state {
            case .ready:
                let request = "GET / HTTP/1.0\r\nHost: \(ip.description)\r\nUser-Agent: Mozilla/5.0\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(request.utf8), completion: .contentProcessed { [self] _ in receive() })
            case .failed, .cancelled, .waiting:
                // .waiting = spojení odmítnuto / nedostupné – na opakování nečekáme.
                finish()
            default:
                break
            }
        }
        queue.asyncAfter(deadline: .now() + timeout.milliseconds / 1000) { [self] in finish() }
        connection.start(queue: queue)
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: limit) { [self] data, _, isComplete, error in
            if let data { received.append(data) }
            if isComplete || error != nil || received.count >= limit { finish() } else { receive() }
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        connection.cancel()
        completion(received.isEmpty ? nil : String(decoding: received, as: UTF8.self))
    }
}
