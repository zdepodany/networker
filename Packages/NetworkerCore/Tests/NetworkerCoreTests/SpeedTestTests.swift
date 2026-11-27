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
}
