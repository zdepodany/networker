import Foundation
import SwiftData
import Testing
@testable import NetworkerCore

@Suite("Topologie")
@MainActor
struct TopologyTests {
    @Test func upstreamHops() throws {
        let output = """
        traceroute to 1.1.1.1 (1.1.1.1), 6 hops max, 40 byte packets
         1  192.168.0.10  3.216 ms
         2  10.240.240.1  4.322 ms
         3  *
         4  100.64.1.1  9.000 ms
         5  46.252.224.81  10.148 ms
         6  10.0.0.1  11.129 ms
        """
        let hops = UpstreamTracer.upstreamHops(from: UpstreamTracer.parse(output), gateway: try #require(IPv4("192.168.0.10")))
        #expect(hops.map(\.description) == ["10.240.240.1", "100.64.1.1"])
    }

    @Test func privateRanges() {
        #expect(IPv4("10.240.240.1")!.isPrivate)
        #expect(IPv4("172.20.0.1")!.isPrivate)
        #expect(!IPv4("172.32.0.1")!.isPrivate)
        #expect(IPv4("192.168.1.1")!.isPrivate)
        #expect(IPv4("100.100.0.1")!.isPrivate)
        #expect(!IPv4("46.252.224.81")!.isPrivate)
    }

    @Test func routerboardIsInfrastructure() {
        var host = DiscoveredHost(ip: IPv4("192.168.0.13")!)
        host.vendor = "Routerboard.com"
        #expect(DeviceClassifier.classify(host) == .accessPoint)
        #expect(DeviceKind.accessPoint.isInfrastructure)
    }

    @Test func removesGhostWithoutMAC() throws {
        let container = try ModelContainer(for: Device.self, PresenceEvent.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let network = LocalNetworkInfo(
            interface: "en0", address: IPv4("192.168.0.148")!,
            subnet: IPv4Subnet(address: IPv4("192.168.0.148")!, mask: IPv4("255.255.255.0")!),
            gateway: IPv4("192.168.0.10")!
        )
        func scan(withMAC: Bool, at date: Date) -> ScanResult {
            var gateway = DiscoveredHost(ip: IPv4("192.168.0.10")!)
            gateway.isGateway = true
            gateway.mac = MACAddress("dc:2c:6e:71:40:d8")
            var ap = DiscoveredHost(ip: IPv4("192.168.0.13")!)
            ap.mac = withMAC ? MACAddress("f4:1e:57:58:62:e0") : nil
            return ScanResult(network: network, hosts: [gateway, ap], startedAt: date, finishedAt: date)
        }
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        DeviceStore.apply(scan(withMAC: true, at: t0), to: context)
        // Sken bez přístupu k MAC → vznikne záznam jen podle IP.
        DeviceStore.apply(scan(withMAC: false, at: t0.addingTimeInterval(60)), to: context)
        let ghost = try #require(try context.fetch(FetchDescriptor<Device>()).first { $0.ipAddress == "192.168.0.13" && $0.macAddress == nil })
        ghost.customName = "AP Recepce"
        DeviceStore.apply(scan(withMAC: true, at: t0.addingTimeInterval(120)), to: context)

        let aps = try context.fetch(FetchDescriptor<Device>()).filter { $0.ipAddress == "192.168.0.13" }
        #expect(aps.count == 1)
        #expect(aps.first?.macAddress == "f4:1e:57:58:62:e0")
        #expect(aps.first?.customName == "AP Recepce")
    }
}

@Suite("Párování Wi-Fi AP")
struct APMatcherTests {
    let candidates: [(id: String, mac: MACAddress)] = [
        ("gateway", MACAddress("dc:2c:6e:71:40:d8")!),
        ("ap13", MACAddress("f4:1e:57:58:62:e0")!),
        ("ap14", MACAddress("f4:1e:57:58:61:a4")!),
        ("ap32", MACAddress("f4:1e:57:58:6c:1b")!),
    ]

    @Test func matchesWirelessInterfaceOffset() {
        #expect(APMatcher.match(MACAddress("f4:1e:57:58:62:e5")!, candidates: candidates) == "ap13")
        #expect(APMatcher.match(MACAddress("f4:1e:57:58:61:a5")!, candidates: candidates) == "ap14")
    }

    @Test func matchesLocallyAdministeredVirtualAP() {
        #expect(APMatcher.match(MACAddress("f6:1e:57:58:6c:1c")!, candidates: candidates) == "ap32")
    }

    @Test func matchesExtenderProxyMAC() {
        let extender: [(id: String, mac: MACAddress)] = [("extender", MACAddress("32:68:93:1c:47:52")!)]
        #expect(APMatcher.match(MACAddress("30:68:93:9c:47:52")!, candidates: extender) == "extender")
        // Bez rozdílu v bitu lokální administrace se jednobitový rozdíl nepočítá.
        #expect(APMatcher.match(MACAddress("32:68:93:9c:47:52")!, candidates: extender) == nil)
    }

    @Test func rejectsUnrelated() {
        #expect(APMatcher.match(MACAddress("f4:1e:57:59:00:00")!, candidates: candidates) == nil)
        #expect(APMatcher.match(MACAddress("a4:83:e7:58:62:e0")!, candidates: candidates) == nil)
    }
}
