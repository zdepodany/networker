import Foundation

/// Souhrn měření latence jednoho cíle za jeden časový úsek (výchozí 5 min).
public struct LatencyBucket: Codable, Sendable, Hashable {
    public static let length: TimeInterval = 5 * 60

    public let start: Date
    public let target: MonitorTarget
    /// Síť (MAC brány), ve které se měřilo.
    public let networkKey: String?
    /// Medián / minimum / maximum úspěšných měření v ms; `nil`, když se nic nevrátilo.
    public let median: Double?
    public let min: Double?
    public let max: Double?
    /// Ztrátovost 0…1.
    public let loss: Double
    /// Počet měření v úseku.
    public let count: Int

    public init(start: Date, target: MonitorTarget, networkKey: String?, median: Double?, min: Double?, max: Double?, loss: Double, count: Int) {
        self.start = start
        self.target = target
        self.networkKey = networkKey
        self.median = median
        self.min = min
        self.max = max
        self.loss = loss
        self.count = count
    }

    /// Začátek úseku, do kterého patří `date`.
    public static func start(for date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / length).rounded(.down) * length)
    }

    /// Souhrny za úsek začínající `start` – jeden na každý cíl, který v něm má měření.
    static func make(from samples: [LatencySample], start: Date, networkKey: String?) -> [LatencyBucket] {
        let end = start.addingTimeInterval(length)
        let inRange = samples.filter { $0.date >= start && $0.date < end }
        return MonitorTarget.allCases.compactMap { target in
            let relevant = inRange.filter { $0.target == target }
            guard !relevant.isEmpty else { return nil }
            let values = relevant.compactMap(\.milliseconds).sorted()
            let round = { (value: Double) in (value * 10).rounded() / 10 }
            return LatencyBucket(
                start: start,
                target: target,
                networkKey: networkKey,
                median: values.isEmpty ? nil : round(values[values.count / 2]),
                min: values.first.map(round),
                max: values.last.map(round),
                loss: round(Double(relevant.count - values.count) / Double(relevant.count) * 100) / 100,
                count: relevant.count
            )
        }
    }
}

/// Obsah souboru s historií internetu.
public struct InternetHistory: Codable, Sendable, Equatable {
    public var savedAt: Date
    public var outages: [Outage]
    public var latency: [LatencyBucket]

    public init(savedAt: Date = .now, outages: [Outage] = [], latency: [LatencyBucket] = []) {
        self.savedAt = savedAt
        self.outages = outages
        self.latency = latency
    }

    /// Jak dlouho historii držíme.
    public static let outageRetention: TimeInterval = 365 * 24 * 3600
    public static let latencyRetention: TimeInterval = 30 * 24 * 3600

    mutating func prune(now: Date = .now) {
        outages.removeAll { ($0.end ?? now) < now.addingTimeInterval(-Self.outageRetention) }
        latency.removeAll { $0.start < now.addingTimeInterval(-Self.latencyRetention) }
    }

    /// Výpadek, který při posledním uložení ještě probíhal (appka mezitím skončila),
    /// uzavřeme časem uložení – víc o něm nevíme.
    mutating func closeOpenOutages() {
        for index in outages.indices where outages[index].end == nil {
            outages[index].end = max(savedAt, outages[index].start)
        }
    }
}

/// Ukládá `InternetHistory` jako JSON (atomicky, mimo hlavní vlákno).
public final class InternetHistoryStore: Sendable {
    public let url: URL
    private let queue = DispatchQueue(label: "networker.internet-history")

    public init(url: URL) {
        self.url = url
    }

    /// `~/Library/Application Support/Networker/internet-history.json`
    public static var defaultURL: URL {
        URL.applicationSupportDirectory
            .appending(path: "Networker", directoryHint: .isDirectory)
            .appending(path: "internet-history.json")
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    public func load() -> InternetHistory? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? Self.decoder.decode(InternetHistory.self, from: data)
    }

    public func save(_ history: InternetHistory) {
        guard let data = try? Self.encoder.encode(history) else { return }
        let url = url
        queue.async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }
}
