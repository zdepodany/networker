import Foundation
import Observation

public struct LatencySample: Identifiable, Sendable, Hashable {
    public let id = UUID()
    public let date: Date
    public let target: MonitorTarget
    /// `nil` = paket ztracen.
    public let milliseconds: Double?
}

public enum MonitorTarget: String, CaseIterable, Codable, Sendable, Identifiable {
    case gateway
    case cloudflare
    case google

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .gateway: "Router"
        case .cloudflare: "Cloudflare (1.1.1.1)"
        case .google: "Google (8.8.8.8)"
        }
    }

    public var isExternal: Bool { self != .gateway }
}

public struct Outage: Identifiable, Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable {
        /// Router odpovídá, internet ne.
        case internet
        /// Neodpovídá ani router (nebo Mac není v síti).
        case network

        public var label: String {
            switch self {
            case .internet: "Internet nedostupný"
            case .network: "Bez připojení k síti"
            }
        }
    }

    public var id: UUID
    public let start: Date
    public var end: Date?
    public var kind: Kind
    /// Síť (MAC brány), ve které výpadek nastal.
    public var networkKey: String?

    public init(id: UUID = UUID(), start: Date, end: Date? = nil, kind: Kind = .internet, networkKey: String? = nil) {
        self.id = id
        self.start = start
        self.end = end
        self.kind = kind
        self.networkKey = networkKey
    }

    public var duration: TimeInterval { (end ?? .now).timeIntervalSince(start) }
}

public enum ConnectionStatus: Sendable {
    case unknown
    case online
    case degraded
    case offline
    case lanOnly

    public var label: String {
        switch self {
        case .unknown: "Zjišťuji…"
        case .online: "Připojeno"
        case .degraded: "Zhoršené připojení"
        case .offline: "Bez připojení"
        case .lanOnly: "Internet nedostupný"
        }
    }
}

/// Průběžné měření latence na router a do internetu, detekce výpadků.
@MainActor
@Observable
public final class InternetMonitor {
    public private(set) var samples: [LatencySample] = []
    /// Výpadky včetně uložené historie (nejstarší první).
    public private(set) var outages: [Outage] = []
    /// Uložené 5minutové souhrny latence (nejstarší první).
    public private(set) var latencyHistory: [LatencyBucket] = []
    public private(set) var status: ConnectionStatus = .unknown
    public private(set) var publicIP: String?
    public private(set) var lastUpdate: Date?

    public var gateway: IPv4?
    /// Aktuální síť – ukládá se k výpadkům a souhrnům latence.
    public var networkKey: String?
    public let interval: Duration
    /// Kolik historie držíme v paměti.
    public let retention: TimeInterval

    private var task: Task<Void, Never>?
    private var lastPublicIPCheck: Date?
    private let historyStore: InternetHistoryStore?
    /// Začátek 5minutového úseku, který se právě měří.
    private var currentBucketStart: Date?

    /// `historyStore` = kam ukládat výpadky a souhrny latence (`nil` = jen v paměti).
    public init(interval: Duration = .seconds(5), retention: TimeInterval = 60 * 60, historyStore: InternetHistoryStore? = nil) {
        self.interval = interval
        self.retention = retention
        self.historyStore = historyStore
        if var history = historyStore?.load() {
            history.closeOpenOutages()
            history.prune()
            outages = history.outages
            latencyHistory = history.latency
        }
    }

    /// Soubor s uloženou historií (pokud se ukládá).
    public var historyURL: URL? { historyStore?.url }

    private func saveHistory(now: Date = .now) {
        guard let historyStore else { return }
        var history = InternetHistory(savedAt: now, outages: outages, latency: latencyHistory)
        history.prune(now: now)
        outages = history.outages
        latencyHistory = history.latency
        historyStore.save(history)
    }

    public func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                guard let interval = self?.interval else { return }
                try? await Task.sleep(for: interval)
            }
        }
    }

    public func stop() {
        task?.cancel()
        task = nil
    }

    // MARK: - Odvozené hodnoty

    public func latest(_ target: MonitorTarget) -> LatencySample? {
        samples.last { $0.target == target }
    }

    /// Medián latence za posledních `window` sekund.
    public func medianLatency(_ target: MonitorTarget, window: TimeInterval = 300) -> Double? {
        let cutoff = Date.now.addingTimeInterval(-window)
        let values = samples.filter { $0.target == target && $0.date >= cutoff }.compactMap(\.milliseconds).sorted()
        guard !values.isEmpty else { return nil }
        return values[values.count / 2]
    }

    /// Ztrátovost paketů 0…1.
    public func packetLoss(_ target: MonitorTarget, window: TimeInterval = 300) -> Double? {
        let cutoff = Date.now.addingTimeInterval(-window)
        let relevant = samples.filter { $0.target == target && $0.date >= cutoff }
        guard !relevant.isEmpty else { return nil }
        return Double(relevant.filter { $0.milliseconds == nil }.count) / Double(relevant.count)
    }

    /// Jitter = průměrná absolutní změna mezi po sobě jdoucími měřeními.
    public func jitter(_ target: MonitorTarget, window: TimeInterval = 300) -> Double? {
        let cutoff = Date.now.addingTimeInterval(-window)
        let values = samples.filter { $0.target == target && $0.date >= cutoff }.compactMap(\.milliseconds)
        guard values.count > 1 else { return nil }
        let diffs = zip(values, values.dropFirst()).map { abs($1 - $0) }
        return diffs.reduce(0, +) / Double(diffs.count)
    }

    // MARK: - Měření

    private func tick() async {
        let now = Date.now
        var targets: [(MonitorTarget, IPv4)] = [
            (.cloudflare, IPv4("1.1.1.1")!),
            (.google, IPv4("8.8.8.8")!),
        ]
        if let gateway { targets.insert((.gateway, gateway), at: 0) }

        let results = await ICMPPinger.ping(targets.map(\.1), timeout: .seconds(2))
        for (target, ip) in targets {
            let ms = results[ip].map { Double($0.components.seconds) * 1000 + Double($0.components.attoseconds) / 1e15 }
            samples.append(LatencySample(date: now, target: target, milliseconds: ms))
        }
        closeBucketIfNeeded(now: now)
        samples.removeAll { $0.date < now.addingTimeInterval(-retention) }
        lastUpdate = now

        updateStatus(now: now, results: results, targets: targets)

        if lastPublicIPCheck.map({ now.timeIntervalSince($0) > 600 }) ?? true, status == .online || status == .degraded {
            lastPublicIPCheck = now
            publicIP = await Self.fetchPublicIP()
        }
    }

    /// Při přechodu do nového 5minutového úseku uloží souhrn toho předchozího.
    private func closeBucketIfNeeded(now: Date) {
        let bucketStart = LatencyBucket.start(for: now)
        defer { currentBucketStart = bucketStart }
        guard let previous = currentBucketStart, previous < bucketStart else { return }
        latencyHistory += LatencyBucket.make(from: samples, start: previous, networkKey: networkKey)
        saveHistory(now: now)
    }

    private func updateStatus(now: Date, results: [IPv4: Duration], targets: [(MonitorTarget, IPv4)]) {
        let externalOK = targets.contains { $0.0.isExternal && results[$0.1] != nil }
        let gatewayOK = targets.contains { $0.0 == .gateway && results[$0.1] != nil }

        let newStatus: ConnectionStatus
        if externalOK {
            let latency = medianLatency(.cloudflare, window: 60) ?? 0
            let loss = packetLoss(.cloudflare, window: 60) ?? 0
            newStatus = (latency > 150 || loss > 0.1) ? .degraded : .online
        } else if gatewayOK {
            newStatus = .lanOnly
        } else {
            newStatus = .offline
        }

        let isDown = newStatus == .lanOnly || newStatus == .offline
        let kind: Outage.Kind = newStatus == .offline ? .network : .internet
        if isDown, outages.last?.end != nil || outages.isEmpty {
            outages.append(Outage(start: now, kind: kind, networkKey: networkKey))
            saveHistory(now: now)
        } else if isDown, let last = outages.indices.last, kind == .network, outages[last].kind != .network {
            // Během výpadku internetu přestal odpovídat i router.
            outages[last].kind = .network
            saveHistory(now: now)
        } else if !isDown, let last = outages.indices.last, outages[last].end == nil {
            outages[last].end = now
            saveHistory(now: now)
        }
        status = newStatus
    }

    private static func fetchPublicIP() async -> String? {
        guard let url = URL(string: "https://api.ipify.org") else { return nil }
        let request = URLRequest(url: url, timeoutInterval: 5)
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return nil }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return IPv4(text) != nil ? text : nil
    }
}
