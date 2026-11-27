import Foundation
import Testing
@testable import NetworkerCore

@Suite("PlayStation: DDP odpověď")
struct PlayStationTests {
    @Test func standbyResponse() throws {
        let response = "HTTP/1.1 620 Server Standby\nhost-id:AABBCCDDEEFF\nhost-type:PS5\nhost-name:PS5-123\nhost-request-port:997\nsystem-version:07020001\ndevice-discovery-protocol-version:00030010\n"
        let status = try #require(PlayStationDiscovery.parse(response))
        #expect(status.isStandby)
        #expect(status.hostType == "PS5")
        #expect(status.hostName == "PS5-123")
        #expect(status.systemVersion == "07020001")
    }

    @Test func awakeResponse() throws {
        let status = try #require(PlayStationDiscovery.parse("HTTP/1.1 200 Ok\r\nhost-type:PS4\r\n"))
        #expect(!status.isStandby)
        #expect(status.hostType == "PS4")
        #expect(status.hostName == nil)
    }

    @Test func rejectsOtherResponses() {
        #expect(PlayStationDiscovery.parse("HTTP/1.1 404 Not Found\n") == nil)
        #expect(PlayStationDiscovery.parse("garbage") == nil)
        #expect(PlayStationDiscovery.parse("") == nil)
    }

    @Test func candidateVendor() {
        #expect(PlayStationDiscovery.isCandidate(vendor: "Sony Interactive Entertainment Inc."))
        #expect(!PlayStationDiscovery.isCandidate(vendor: "Sony Corporation"))
        #expect(!PlayStationDiscovery.isCandidate(vendor: nil))
    }
}
