import Foundation
import Testing
@testable import NetworkerCore

@Suite("Akce: Wake-on-LAN a webové rozhraní")
struct ActionsTests {
    @Test func magicPacketLayout() throws {
        let mac = try #require(MACAddress("aa:bb:cc:dd:ee:ff"))
        let packet = WakeOnLAN.magicPacket(for: mac)
        #expect(packet.count == 102)
        #expect(packet.prefix(6).allSatisfy { $0 == 0xFF })
        for index in 0..<16 {
            let start = 6 + index * 6
            #expect(Array(packet[start..<(start + 6)]) == mac.bytes)
        }
    }

    @Test func wakeDestinations() throws {
        let subnet = IPv4Subnet(address: try #require(IPv4("192.168.1.107")), mask: try #require(IPv4("255.255.255.0")))
        #expect(WakeOnLAN.destinations(subnet: subnet).map(\.description) == ["192.168.1.255", "255.255.255.255"])
        #expect(WakeOnLAN.destinations(subnet: nil).map(\.description) == ["255.255.255.255"])
    }

    @Test func webInterfaceURL() throws {
        let ip = try #require(IPv4("192.168.1.1"))
        #expect(WebInterface.url(ip, port: 80, scheme: "http")?.absoluteString == "http://192.168.1.1")
        #expect(WebInterface.url(ip, port: 443, scheme: "https")?.absoluteString == "https://192.168.1.1")
        #expect(WebInterface.url(ip, port: 8080, scheme: "http")?.absoluteString == "http://192.168.1.1:8080")
    }
}
