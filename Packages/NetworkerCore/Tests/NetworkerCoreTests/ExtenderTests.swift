import Foundation
import SwiftData
import Testing
@testable import NetworkerCore

@Suite("Wi-Fi extender")
@MainActor
struct ExtenderTests {
    let gatewayMAC = MACAddress("f0:09:0d:5a:3c:10")!
    let extenderMAC = MACAddress("32:68:93:1c:47:52")!

    func makeContext() throws -> ModelContext {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Device.self, PresenceEvent.self, configurations: configuration)
        return ModelContext(container)
    }

    func host(_ ip: String, mac: MACAddress?, extender: Bool = false, bonjourName: String? = nil) -> DiscoveredHost {
        var h = DiscoveredHost(ip: IPv4(ip)!)
        h.mac = mac
        h.isExtender = extender
        h.latency = .milliseconds(5)
        if let bonjourName { h.services = [BonjourService(name: bonjourName, type: "_hap._tcp", txt: [:])] }
        return h
    }

    func scan(_ hosts: [DiscoveredHost], at date: Date) -> ScanResult {
        var gateway = host("192.168.1.1", mac: gatewayMAC)
        gateway.isGateway = true
        let network = LocalNetworkInfo(
            interface: "en0",
            address: IPv4("192.168.1.107")!,
            subnet: IPv4Subnet(address: IPv4("192.168.1.107")!, mask: IPv4("255.255.255.0")!),
            gateway: IPv4("192.168.1.1")!
        )
        return ScanResult(network: network, hosts: [gateway] + hosts, startedAt: date, finishedAt: date)
    }

    func devices(_ context: ModelContext) throws -> [Device] {
        try context.fetch(FetchDescriptor<Device>()).filter { !$0.isGateway }.sorted { $0.ipSortKey < $1.ipSortKey }
    }

    @Test func clientMovesFromExtenderToRouter() throws {
        let context = try makeContext()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        DeviceStore.apply(scan([
            host("192.168.1.110", mac: extenderMAC, extender: true),
            host("192.168.1.200", mac: extenderMAC, bonjourName: "MSL120-2196"),
        ], at: t0), to: context)
        let bulb = try #require(try devices(context).first { $0.isBehindExtender })
        bulb.customName = "Žárovka Meross"

        // Žárovka se připojí přímo k routeru: vlastní MAC, jiná IP, stejné jméno.
        let summary = DeviceStore.apply(scan([
            host("192.168.1.110", mac: extenderMAC, extender: true),
            host("192.168.1.101", mac: MACAddress("c4:e7:ae:4f:21:96")!, bonjourName: "MSL120-2196"),
        ], at: t0.addingTimeInterval(120)), to: context)
        let bulbs = try devices(context).filter { $0.kind != .extender }
        #expect(bulbs.count == 1)
        #expect(bulbs.first?.customName == "Žárovka Meross")
        #expect(bulbs.first?.macAddress == "c4:e7:ae:4f:21:96")
        #expect(bulbs.first?.isBehindExtender == false)
        #expect(bulbs.first?.events.count == 2)
        #expect(summary.newDeviceIDs.isEmpty)
    }

    @Test func doesNotMergeAmbiguousNames() throws {
        let context = try makeContext()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        DeviceStore.apply(scan([
            host("192.168.1.110", mac: extenderMAC, extender: true),
            host("192.168.1.200", mac: extenderMAC, bonjourName: "Žárovka"),
        ], at: t0), to: context)
        DeviceStore.apply(scan([
            host("192.168.1.110", mac: extenderMAC, extender: true),
            host("192.168.1.101", mac: MACAddress("c4:e7:ae:4f:21:96")!, bonjourName: "Žárovka"),
            host("192.168.1.102", mac: MACAddress("c4:e7:ae:4f:21:97")!, bonjourName: "Žárovka"),
        ], at: t0.addingTimeInterval(120)), to: context)
        #expect(try devices(context).filter { $0.kind != .extender }.count == 3)
    }

    @Test func detectionMarkers() {
        #expect(ExtenderDetector.looksLikeExtender("<script src=\"/js/tplink-repeater.js\">"))
        #expect(ExtenderDetector.looksLikeExtender("RE305 Range Extender"))
        #expect(!ExtenderDetector.looksLikeExtender("<title>Printer status</title>"))
    }

    @Test func splitsPreviouslyMergedDevice() throws {
        let context = try makeContext()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        // Stará verze: extender nerozpoznán → žárovka a extender jsou jedno zařízení.
        DeviceStore.apply(scan([
            host("192.168.1.200", mac: extenderMAC, bonjourName: "MSL120-2196"),
            host("192.168.1.110", mac: extenderMAC),
        ], at: t0), to: context)
        let merged = try #require(try devices(context).first)
        merged.customName = "Chytrá žárovka Meross"
        let count1 = try devices(context).count
        #expect(count1 == 1)

        // Nová verze: .110 je extender → rozdělení, vlastní jméno zůstane žárovce.
        DeviceStore.apply(scan([
            host("192.168.1.200", mac: extenderMAC, bonjourName: "MSL120-2196"),
            host("192.168.1.110", mac: extenderMAC, extender: true),
        ], at: t0.addingTimeInterval(120)), to: context)

        let result = try devices(context)
        #expect(result.count == 2)
        let extender = try #require(result.first { $0.ipAddress == "192.168.1.110" })
        let bulb = try #require(result.first { $0.ipAddress == "192.168.1.200" })
        #expect(extender.kind == .extender)
        #expect(!extender.isBehindExtender)
        #expect(bulb.isBehindExtender)
        #expect(bulb.customName == "Chytrá žárovka Meross")
        #expect(bulb.id == merged.id)
        #expect(bulb.otherIPAddresses.isEmpty)
    }

    @Test func staysSplitWhenDetectionMisses() throws {
        let context = try makeContext()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        DeviceStore.apply(scan([
            host("192.168.1.110", mac: extenderMAC, extender: true),
            host("192.168.1.200", mac: extenderMAC, bonjourName: "MSL120-2196"),
            host("192.168.1.112", mac: extenderMAC),
        ], at: t0), to: context)
        let count3 = try devices(context).count
        #expect(count3 == 3)

        // Extender tentokrát webové rozhraní nevrátil – rozdělení musí vydržet.
        DeviceStore.apply(scan([
            host("192.168.1.110", mac: extenderMAC),
            host("192.168.1.200", mac: extenderMAC, bonjourName: "MSL120-2196"),
            host("192.168.1.112", mac: extenderMAC),
        ], at: t0.addingTimeInterval(120)), to: context)
        let result = try devices(context)
        #expect(result.count == 3)
        #expect(result.first { $0.ipAddress == "192.168.1.110" }?.kind == .extender)
        #expect(result.allSatisfy { $0.isOnline })
    }

    @Test func clientKeepsIdentityWhenIPChanges() throws {
        let context = try makeContext()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        DeviceStore.apply(scan([
            host("192.168.1.110", mac: extenderMAC, extender: true),
            host("192.168.1.200", mac: extenderMAC, bonjourName: "MSL120-2196"),
        ], at: t0), to: context)
        let bulbID = try #require(try devices(context).first { $0.ipAddress == "192.168.1.200" }?.id)

        let summary = DeviceStore.apply(scan([
            host("192.168.1.110", mac: extenderMAC, extender: true),
            host("192.168.1.201", mac: extenderMAC, bonjourName: "MSL120-2196"),
        ], at: t0.addingTimeInterval(120)), to: context)

        let result = try devices(context)
        #expect(result.count == 2)
        #expect(summary.newDeviceIDs.isEmpty)
        #expect(result.first { $0.ipAddress == "192.168.1.201" }?.id == bulbID)
    }

    @Test func clientGoesOfflineIndependently() throws {
        let context = try makeContext()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let both = [
            host("192.168.1.110", mac: extenderMAC, extender: true),
            host("192.168.1.112", mac: extenderMAC),
        ]
        DeviceStore.apply(scan(both, at: t0), to: context)
        for i in 1...DeviceStore.offlineAfterMissedScans {
            DeviceStore.apply(scan([both[0]], at: t0.addingTimeInterval(Double(i) * 120)), to: context)
        }
        let result = try devices(context)
        #expect(result.first { $0.ipAddress == "192.168.1.110" }?.isOnline == true)
        #expect(result.first { $0.ipAddress == "192.168.1.112" }?.isOnline == false)
    }
}
