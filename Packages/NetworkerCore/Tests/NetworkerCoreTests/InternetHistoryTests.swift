import Foundation
import Testing
@testable import NetworkerCore

@Suite struct InternetHistoryTests {
    @Test func bucketStartIsAligned() {
        let date = Date(timeIntervalSince1970: 1_000_000_123)
        #expect(LatencyBucket.start(for: date).timeIntervalSince1970 == 999_999_900)
    }

    @Test func bucketAggregation() {
        let start = Date(timeIntervalSince1970: 999_999_900)
        let samples = [
            LatencySample(date: start, target: .cloudflare, milliseconds: 12.34),
            LatencySample(date: start.addingTimeInterval(5), target: .cloudflare, milliseconds: nil),
            LatencySample(date: start.addingTimeInterval(10), target: .cloudflare, milliseconds: 20),
            LatencySample(date: start.addingTimeInterval(15), target: .cloudflare, milliseconds: 30),
            LatencySample(date: start.addingTimeInterval(300), target: .cloudflare, milliseconds: 99),
            LatencySample(date: start, target: .gateway, milliseconds: nil),
        ]
        let buckets = LatencyBucket.make(from: samples, start: start, networkKey: "net")
        let cloudflare = buckets.first { $0.target == .cloudflare }
        #expect(cloudflare?.count == 4)
        #expect(cloudflare?.median == 20)
        #expect(cloudflare?.min == 12.3)
        #expect(cloudflare?.max == 30)
        #expect(cloudflare?.loss == 0.25)
        let gateway = buckets.first { $0.target == .gateway }
        #expect(gateway?.median == nil)
        #expect(gateway?.loss == 1)
        #expect(!buckets.contains { $0.target == .google })
    }

    @Test func roundTripAndClosingOpenOutage() throws {
        let saved = Date(timeIntervalSince1970: 1_000_000_000)
        let history = InternetHistory(
            savedAt: saved,
            outages: [Outage(start: saved.addingTimeInterval(-60), kind: .network, networkKey: "net")],
            latency: [LatencyBucket(start: saved, target: .gateway, networkKey: nil, median: 2, min: 1, max: 3, loss: 0, count: 60)]
        )
        let data = try InternetHistoryStore.encoder.encode(history)
        var decoded = try InternetHistoryStore.decoder.decode(InternetHistory.self, from: data)
        #expect(decoded == history)
        decoded.closeOpenOutages()
        #expect(decoded.outages[0].end == saved)
        #expect(decoded.outages[0].duration == 60)
    }

    @Test func pruneDropsOldEntries() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        var history = InternetHistory(
            outages: [
                Outage(start: now.addingTimeInterval(-400 * 86400), end: now.addingTimeInterval(-399 * 86400)),
                Outage(start: now.addingTimeInterval(-3600), end: now),
            ],
            latency: [
                LatencyBucket(start: now.addingTimeInterval(-31 * 86400), target: .google, networkKey: nil, median: 1, min: 1, max: 1, loss: 0, count: 1),
                LatencyBucket(start: now.addingTimeInterval(-86400), target: .google, networkKey: nil, median: 1, min: 1, max: 1, loss: 0, count: 1),
            ]
        )
        history.prune(now: now)
        #expect(history.outages.count == 1)
        #expect(history.latency.count == 1)
    }
}
