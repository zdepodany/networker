import Foundation
import Observation

// MARK: - Modely

public enum SpeedTestPhase: String, Sendable, Codable, CaseIterable {
    case latency
    case download
    case upload

    public var label: String {
        switch self {
        case .latency: "Latence"
        case .download: "Stahování"
        case .upload: "Odesílání"
        }
    }
}

/// Jeden bod průběhu rychlosti během testu (pro živý graf).
public struct ThroughputSample: Identifiable, Sendable, Hashable {
    public let id = UUID()
    public let phase: SpeedTestPhase
    /// Sekundy od začátku dané fáze.
    public let elapsed: Double
    public let mbps: Double
}

public struct SpeedTestResult: Identifiable, Sendable, Codable, Hashable {
    public var id = UUID()
    public var date: Date
    public var downloadMbps: Double
    public var uploadMbps: Double
    /// Latence bez zátěže (medián ICMP na 1.1.1.1).
    public var idleLatencyMs: Double?
    public var idleJitterMs: Double?
    /// Latence během stahování / odesílání – ukazuje bufferbloat.
    public var downloadLatencyMs: Double?
    public var uploadLatencyMs: Double?
    /// Datacentrum Cloudflare (IATA kód letiště, např. PRG).
    public var server: String?
    public var publicIP: String?
    /// Síť, ve které se měřilo (MAC brány – viz `DeviceStore.networkKey`).
    public var networkKey: String?
    /// Název Wi-Fi sítě (SSID) v době měření; u kabelu `nil`.
    public var networkName: String? = nil

    /// Nárůst latence pod zátěží oproti klidu (horší z obou směrů).
    public var latencyIncreaseMs: Double? {
        guard let idleLatencyMs else { return nil }
        let loaded = [downloadLatencyMs, uploadLatencyMs].compactMap { $0 }.max()
        return loaded.map { max(0, $0 - idleLatencyMs) }
    }

    /// Známka bufferbloatu podle nárůstu latence pod zátěží.
    public var bufferbloatGrade: String? {
        guard let increase = latencyIncreaseMs else { return nil }
        switch increase {
        case ..<5: return "A+"
        case ..<30: return "A"
        case ..<60: return "B"
        case ..<200: return "C"
        case ..<400: return "D"
        default: return "F"
        }
    }
}

public enum SpeedTestError: LocalizedError, Sendable {
    case serverUnreachable
    case noData

    public var errorDescription: String? {
        switch self {
        case .serverUnreachable: "Měřicí server není dostupný. Zkontroluj připojení k internetu."
        case .noData: "Nepodařilo se přenést žádná data."
        }
    }
}

// MARK: - Tester

/// Měření rychlosti internetu proti serverům Cloudflare (speed.cloudflare.com).
///
/// Postup: latence v klidu (ICMP) → stahování → odesílání. Přenos běží v několika paralelních
/// spojeních (každé má vlastní `URLSession`, aby nesdílela jedno TCP/HTTP2 spojení). Prvních
/// pár sekund se do výsledku nepočítá – TCP slow start by ho podhodnotil. Během přenosu se
/// průběžně pinguje, z čehož vychází latence pod zátěží (bufferbloat).
@MainActor
@Observable
public final class SpeedTester {
    public struct Configuration: Sendable {
        public var transferDuration: Double = 10
        public var warmup: Double = 2
        public var downloadStreams = 6
        public var uploadStreams = 4
        public var downloadChunk = 25_000_000
        public var uploadChunk = 8_000_000
        public var idlePings = 10
        public var historyLimit = 200

        public init() {}
    }

    public private(set) var phase: SpeedTestPhase?
    /// Průběh celého testu 0…1.
    public private(set) var progress: Double = 0
    /// Okamžitá rychlost v aktuální fázi.
    public private(set) var currentMbps: Double?
    /// Výsledek, který se právě skládá (nebo poslední dokončený).
    public private(set) var current: SpeedTestResult?
    public private(set) var throughput: [ThroughputSample] = []
    public private(set) var history: [SpeedTestResult] = []
    public private(set) var lastError: String?

    public var isRunning: Bool { task != nil }

    public let configuration: Configuration
    private let defaults: UserDefaults
    private let historyKey = "speedtest.history"
    private var task: Task<Void, Never>?

    private static let baseURL = URL(string: "https://speed.cloudflare.com")!
    private static let pingTarget = IPv4("1.1.1.1")!

    public init(configuration: Configuration = Configuration(), defaults: UserDefaults = .standard) {
        self.configuration = configuration
        self.defaults = defaults
        if let data = defaults.data(forKey: historyKey),
           let saved = try? JSONDecoder().decode([SpeedTestResult].self, from: data) {
            history = saved
        }
    }

    public func start(networkKey: String?, networkName: String? = nil) {
        guard task == nil else { return }
        lastError = nil
        throughput = []
        progress = 0
        currentMbps = nil
        current = SpeedTestResult(date: .now, downloadMbps: 0, uploadMbps: 0, networkKey: networkKey, networkName: networkName)
        task = Task { [weak self] in
            await self?.run()
            self?.task = nil
            self?.phase = nil
            self?.currentMbps = nil
        }
    }

    public func cancel() {
        task?.cancel()
    }

    public func deleteResult(_ id: SpeedTestResult.ID) {
        history.removeAll { $0.id == id }
        saveHistory()
    }

    public func deleteResults(_ ids: Set<SpeedTestResult.ID>) {
        history.removeAll { ids.contains($0.id) }
        saveHistory()
    }

    /// Klíče sítí z historie, od naposledy měřené.
    public var historyNetworkKeys: [String?] {
        var seen: Set<String?> = []
        return history.map(\.networkKey).filter { seen.insert($0).inserted }
    }

    public func clearHistory() {
        history = []
        saveHistory()
    }

    // MARK: - Průběh

    private func run() async {
        do {
            phase = .latency
            let info = try await Self.serverInfo()
            current?.server = info.colo
            current?.publicIP = info.ip

            let idle = await measureIdleLatency()
            current?.idleLatencyMs = idle.median
            current?.idleJitterMs = idle.jitter
            progress = 0.1
            try Task.checkCancellation()

            phase = .download
            let down = try await measureTransfer(.download, progressRange: 0.1...0.55)
            current?.downloadMbps = down.mbps
            current?.downloadLatencyMs = down.loadedLatency
            try Task.checkCancellation()

            phase = .upload
            let up = try await measureTransfer(.upload, progressRange: 0.55...1)
            current?.uploadMbps = up.mbps
            current?.uploadLatencyMs = up.loadedLatency
            progress = 1

            if let current {
                history.insert(current, at: 0)
                if history.count > configuration.historyLimit {
                    history.removeLast(history.count - configuration.historyLimit)
                }
                saveHistory()
            }
        } catch is CancellationError {
            current = nil
        } catch {
            lastError = error.localizedDescription
            current = nil
        }
    }

    private func saveHistory() {
        if let data = try? JSONEncoder().encode(history) {
            defaults.set(data, forKey: historyKey)
        }
    }

    // MARK: - Latence

    private func measureIdleLatency() async -> (median: Double?, jitter: Double?) {
        var values: [Double] = []
        for index in 0..<configuration.idlePings {
            if Task.isCancelled { break }
            if let rtt = await ICMPPinger.ping(Self.pingTarget, timeout: .seconds(1)) {
                values.append(rtt.milliseconds)
            }
            progress = 0.1 * Double(index + 1) / Double(configuration.idlePings)
            try? await Task.sleep(for: .milliseconds(100))
        }
        return (Self.median(values), Self.jitter(values))
    }

    nonisolated static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
    }

    nonisolated static func jitter(_ values: [Double]) -> Double? {
        guard values.count > 1 else { return nil }
        let diffs = zip(values, values.dropFirst()).map { abs($1 - $0) }
        return diffs.reduce(0, +) / Double(diffs.count)
    }

    // MARK: - Přenos

    private func measureTransfer(_ phase: SpeedTestPhase, progressRange: ClosedRange<Double>) async throws -> (mbps: Double, loadedLatency: Double?) {
        let counter = ByteCounter()
        let streams = phase == .download ? configuration.downloadStreams : configuration.uploadStreams
        let request = makeRequest(for: phase)
        let payload = phase == .upload ? Data(count: configuration.uploadChunk) : nil
        let workers = (0..<streams).map { _ in TransferWorker(counter: counter, request: request, payload: payload) }
        workers.forEach { $0.start() }
        defer { workers.forEach { $0.stop() } }

        let duration = configuration.transferDuration
        let warmup = configuration.warmup
        let start = ContinuousClock.now
        var history: [(t: Double, bytes: Int)] = [(0, 0)]
        var bytesAtWarmup: (t: Double, bytes: Int)?

        // Pingy pod zátěží běží souběžně se vzorkováním.
        let pingTask = Task.detached { () -> [Double] in
            var values: [Double] = []
            try? await Task.sleep(for: .seconds(warmup))
            while !Task.isCancelled {
                if let rtt = await ICMPPinger.ping(Self.pingTarget, timeout: .seconds(1)) {
                    values.append(rtt.milliseconds)
                }
                try? await Task.sleep(for: .milliseconds(300))
            }
            return values
        }

        while true {
            try? await Task.sleep(for: .milliseconds(200))
            let t = (ContinuousClock.now - start).milliseconds / 1000
            let bytes = counter.total
            history.append((t, bytes))
            if bytesAtWarmup == nil, t >= warmup { bytesAtWarmup = (t, bytes) }

            // Okamžitá rychlost z posledních ~1 s.
            if let reference = history.last(where: { t - $0.t >= 1 }) ?? history.first, t > reference.t {
                let mbps = Double(bytes - reference.bytes) * 8 / (t - reference.t) / 1_000_000
                currentMbps = mbps
                throughput.append(ThroughputSample(phase: phase, elapsed: t, mbps: mbps))
            }
            progress = progressRange.lowerBound + (progressRange.upperBound - progressRange.lowerBound) * min(t / duration, 1)

            if Task.isCancelled || t >= duration || counter.failed { break }
        }
        pingTask.cancel()
        let loadedPings = await pingTask.value

        try Task.checkCancellation()
        if counter.failed, counter.total == 0 { throw SpeedTestError.serverUnreachable }

        guard let end = history.last else { throw SpeedTestError.noData }
        let reference = bytesAtWarmup ?? history.first!
        let elapsed = end.t - reference.t
        guard elapsed > 0, end.bytes > reference.bytes else { throw SpeedTestError.noData }
        let mbps = Double(end.bytes - reference.bytes) * 8 / elapsed / 1_000_000
        return (mbps, Self.median(loadedPings))
    }

    private func makeRequest(for phase: SpeedTestPhase) -> URLRequest {
        switch phase {
        case .upload:
            var request = URLRequest(url: Self.baseURL.appending(path: "__up"))
            request.httpMethod = "POST"
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            return request
        case .download, .latency:
            var components = URLComponents(url: Self.baseURL.appending(path: "__down"), resolvingAgainstBaseURL: false)!
            components.queryItems = [URLQueryItem(name: "bytes", value: String(configuration.downloadChunk))]
            return URLRequest(url: components.url!)
        }
    }

    /// Datacentrum (z hlavičky CF-RAY, např. `…-PRG`) a veřejná IP.
    private static func serverInfo() async throws -> (colo: String?, ip: String?) {
        var request = URLRequest(url: baseURL.appending(path: "__down").appending(queryItems: [URLQueryItem(name: "bytes", value: "0")]))
        request.timeoutInterval = 5
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw SpeedTestError.serverUnreachable
        }
        let colo = (http.value(forHTTPHeaderField: "cf-ray")?.split(separator: "-").last).map(String.init)
        return (colo, http.value(forHTTPHeaderField: "cf-meta-ip"))
    }
}

// MARK: - Pomocné třídy přenosu

/// Thread-safe počítadlo přenesených bajtů sdílené všemi spojeními.
final class ByteCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes = 0
    private var errors = 0

    var total: Int { lock.withLock { bytes } }
    /// Přenos opakovaně selhává (server odmítá, není síť…).
    var failed: Bool { lock.withLock { errors >= 3 && bytes == 0 } }

    func add(_ count: Int) { lock.withLock { bytes += count } }
    func recordError() { lock.withLock { errors += 1 } }
}

/// Jedno spojení: dokola stahuje / odesílá blok dat, dokud není zastaveno.
final class TransferWorker: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let counter: ByteCounter
    private let request: URLRequest
    private let payload: Data?
    private let lock = NSLock()
    private var session: URLSession?
    private var stopped = false

    init(counter: ByteCounter, request: URLRequest, payload: Data?) {
        self.counter = counter
        self.request = request
        self.payload = payload
    }

    func start() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 15
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        lock.withLock { session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue) }
        next()
    }

    func stop() {
        let session = lock.withLock {
            stopped = true
            return self.session
        }
        session?.invalidateAndCancel()
    }

    private func next() {
        let session: URLSession? = lock.withLock { stopped ? nil : self.session }
        guard let session else { return }
        let task = if let payload {
            session.uploadTask(with: request, from: payload)
        } else {
            session.dataTask(with: request)
        }
        task.resume()
    }

    // MARK: URLSessionDataDelegate

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse) async -> URLSession.ResponseDisposition {
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            return .cancel  // dokončí se s chybou → započítá se v didCompleteWithError
        }
        return .allow
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if payload == nil { counter.add(data.count) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        counter.add(Int(bytesSent))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if error != nil, !lock.withLock({ stopped }) {
            counter.recordError()
            // Krátká pauza, ať při chybě nezahlcujeme server.
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.next() }
            return
        }
        next()
    }
}
