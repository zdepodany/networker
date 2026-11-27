import Foundation
import Testing
@testable import NetworkerCore

@Suite struct SpeedTestTests {
    @Test func medianAndJitter() {
        #expect(SpeedTester.median([]) == nil)
        #expect(SpeedTester.median([3, 1, 2]) == 2)
        #expect(SpeedTester.median([4, 1, 3, 2]) == 2.5)
        #expect(SpeedTester.jitter([10]) == nil)
        #expect(SpeedTester.jitter([10, 14, 12]) == 3)
    }

    @Test func bufferbloatGrade() {
        var result = SpeedTestResult(date: .now, downloadMbps: 100, uploadMbps: 20, idleLatencyMs: 10)
        #expect(result.bufferbloatGrade == nil)
        result.downloadLatencyMs = 12
        #expect(result.bufferbloatGrade == "A+")
        result.uploadLatencyMs = 90
        #expect(result.latencyIncreaseMs == 80)
        #expect(result.bufferbloatGrade == "C")
    }

    @Test func historyRoundTrip() throws {
        let result = SpeedTestResult(date: .now, downloadMbps: 250.5, uploadMbps: 30, server: "PRG")
        let decoded = try JSONDecoder().decode(SpeedTestResult.self, from: JSONEncoder().encode(result))
        #expect(decoded == result)
    }

    @Test func decodesResultWithoutNetworkName() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","date":0,"downloadMbps":100,"uploadMbps":20,"networkKey":"aa:bb:cc:dd:ee:ff"}"#
        let result = try JSONDecoder().decode(SpeedTestResult.self, from: Data(json.utf8))
        #expect(result.networkKey == "aa:bb:cc:dd:ee:ff")
        #expect(result.networkName == nil)
    }

    @MainActor @Test func historyPerNetwork() throws {
        let defaults = try #require(UserDefaults(suiteName: "SpeedTestTests-\(UUID())"))
        let results = [
            SpeedTestResult(date: .now, downloadMbps: 1, uploadMbps: 1, networkKey: "b"),
            SpeedTestResult(date: .now, downloadMbps: 2, uploadMbps: 1, networkKey: "a"),
            SpeedTestResult(date: .now, downloadMbps: 3, uploadMbps: 1, networkKey: "b"),
            SpeedTestResult(date: .now, downloadMbps: 4, uploadMbps: 1, networkKey: nil),
        ]
        defaults.set(try JSONEncoder().encode(results), forKey: "speedtest.history")
        let tester = SpeedTester(defaults: defaults)
        #expect(tester.historyNetworkKeys == ["b", "a", nil])

        tester.deleteResults(Set(results.filter { $0.networkKey == "b" }.map(\.id)))
        #expect(tester.history.map(\.downloadMbps) == [2, 4])
    }
}
