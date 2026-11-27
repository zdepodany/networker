import Foundation
import Network

/// Hledání webového rozhraní zařízení (router, extender, tiskárna, NAS…).
///
/// Jen zkouší TCP spojení na obvyklé porty – nic nestahuje. Otevřený port 80 neznamená vždy
/// administraci, ale u domácích zařízení to tak v drtivé většině je.
public enum WebInterface {
    /// Pořadí určuje prioritu: HTTP na 80 (prohlížeč případně sám přesměruje na HTTPS), pak HTTPS
    /// a alternativní porty.
    static let candidates: [(port: UInt16, scheme: String)] = [
        (80, "http"), (443, "https"), (8080, "http"), (8443, "https"),
    ]

    /// Adresa webového rozhraní, nebo `nil`, když žádný port neodpověděl.
    public static func find(_ ip: IPv4, timeout: Duration = .seconds(1.5)) async -> URL? {
        let open = await withTaskGroup(of: (Int, Bool).self) { group in
            for (index, candidate) in candidates.enumerated() {
                group.addTask { (index, await isOpen(ip, port: candidate.port, timeout: timeout)) }
            }
            var open: Set<Int> = []
            for await (index, isOpen) in group where isOpen { open.insert(index) }
            return open
        }
        guard let index = open.min() else { return nil }
        return url(ip, port: candidates[index].port, scheme: candidates[index].scheme)
    }

    static func url(_ ip: IPv4, port: UInt16, scheme: String) -> URL? {
        let isDefault = (scheme == "http" && port == 80) || (scheme == "https" && port == 443)
        return URL(string: isDefault ? "\(scheme)://\(ip)" : "\(scheme)://\(ip):\(port)")
    }

    static func isOpen(_ ip: IPv4, port: UInt16, timeout: Duration) async -> Bool {
        await withCheckedContinuation { continuation in
            PortProbe(ip: ip, port: port, timeout: timeout) { continuation.resume(returning: $0) }.start()
        }
    }
}

/// Jeden pokus o TCP spojení. Stav se mění jen na její sériové frontě.
private final class PortProbe: @unchecked Sendable {
    private let connection: NWConnection
    private let timeout: Duration
    private let completion: (Bool) -> Void
    private let queue = DispatchQueue(label: "networker.port-probe")
    private var finished = false

    init(ip: IPv4, port: UInt16, timeout: Duration, completion: @escaping (Bool) -> Void) {
        connection = NWConnection(host: NWEndpoint.Host(ip.description), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        self.timeout = timeout
        self.completion = completion
    }

    func start() {
        connection.stateUpdateHandler = { [self] state in
            switch state {
            case .ready: finish(true)
            // .waiting = spojení odmítnuto / nedostupné – na opakování nečekáme.
            case .failed, .waiting, .cancelled: finish(false)
            default: break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + timeout.milliseconds / 1000) { [self] in finish(false) }
    }

    private func finish(_ isOpen: Bool) {
        guard !finished else { return }
        finished = true
        connection.stateUpdateHandler = nil
        connection.cancel()
        completion(isOpen)
    }
}
