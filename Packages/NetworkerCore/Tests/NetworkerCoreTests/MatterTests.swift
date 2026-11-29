import Foundation
import SwiftData
import Testing
@testable import NetworkerCore

@Suite("Matter a Thread")
@MainActor
struct MatterTests {
    let gatewayMAC = MACAddress("f0:09:0d:5a:3c:10")!
    let homePodMAC = MACAddress("a4:d9:69:12:34:56")!

    // MARK: Parsování dns-sd

    @Test func resolveOutput() {
        let output = """
        Lookup F6571113A330F195-000000000FCD3D49._matter._tcp.local.
        DATE: ---Fri 27 Nov 2026---
        16:12:48.099  ...STARTING...
        16:12:48.099  F6571113A330F195-000000000FCD3D49._matter._tcp.local. can be reached at FE2747E1AD8D4D73.local.:5540 (interface 11)
         SII=2000 SAI=1000 SAT=4000
        """
        #expect(MatterDiscovery.parseResolveOutput(output) == "FE2747E1AD8D4D73")
        #expect(MatterDiscovery.parseResolveOutput("Lookup X\n...STARTING...") == nil)
    }

    @Test func browseOutput() {
        let output = """
        Browsing for _matterc._udp.local.
        DATE: ---Sat 28 Nov 2026---
        18:02:27.656  ...STARTING...
        Timestamp     A/R    Flags  if Domain               Service Type         Instance Name
        18:02:27.657  Add        2  11 local.               _matterc._udp.       349D9EBAF9FFC421
        18:02:27.658  Add        2  11 local.               _matterc._udp.       Senzor obývák
        18:02:29.100  Rmv        0  11 local.               _matterc._udp.       0011223344556677
        """
        #expect(BonjourDiscovery.parseBrowseOutput(output) == ["349D9EBAF9FFC421", "Senzor obývák"])
    }

    @Test func resolveTXT() {
        let output = """
        Lookup 349D9EBAF9FFC421._matterc._udp.local.
        DATE: ---Sat 28 Nov 2026---
        18:02:41.685  ...STARTING...
        18:02:41.686  349D9EBAF9FFC421._matterc._udp.local. can be reached at 7606F92E828F366D.local.:5540 (interface 11)
         VP=4476+32773 SII=17000 CM=2 DN=Ob\\ pokoj PH=36 X
        """
        let txt = MatterDiscovery.parseResolveTXT(output)
        #expect(txt["VP"] == "4476+32773")
        #expect(txt["DN"] == "Ob pokoj")
        #expect(txt["X"] == "")
        #expect(MatterDiscovery.parseResolveTXT("Lookup X\n...STARTING...").isEmpty)
    }

    @Test func addressOutput() {
        let output = """
        Timestamp     A/R  Flags         IF  Hostname                               Address                                      TTL
        16:13:05.048  Add  40000003      11  Obyvaci-pokoj.local.                   FE80:0000:0000:0000:00D7:D13A:3900:1584%en0  4500
        16:13:05.048  Add  40000003      11  Obyvaci-pokoj.local.                   FD21:6556:7346:453F:000B:FDEB:4242:50F2%<0>  4500
        16:13:05.048  Add  40000002      11  Obyvaci-pokoj.local.                   192.168.1.102                                4500
        16:13:02.025  Add  40000002      11  FE2747E1AD8D4D73.local.                0.0.0.0                                      1   No Such Record
        """
        let parsed = MatterDiscovery.parseAddressOutput(output)
        #expect(parsed.ipv4 == [IPv4("192.168.1.102")!])
        #expect(parsed.ipv6 == ["fe80::d7:d13a:3900:1584", "fd21:6556:7346:453f:b:fdeb:4242:50f2"])
    }

    @Test func nodeIdentity() {
        let thread = MatterNode(hostname: "FE2747E1AD8D4D73", instances: ["F6571113A330F195-000000000FCD3D49", "16C3CD113BB32929-00000000AA84AE6C"])
        #expect(thread.isThread)
        #expect(thread.macAddress == nil)
        #expect(thread.fabricCount == 2)
        #expect(thread.shortID == "4D73")

        let wifi = MatterNode(hostname: "A4D969123456", instances: ["F6571113A330F195-00000000B42431B7"])
        #expect(!wifi.isThread)
        #expect(wifi.macAddress == homePodMAC)
    }

    @Test func groupsInstancesByHostname() {
        let nodes = BonjourDiscovery.matterNodes(from: [
            "F6571113A330F195-000000000FCD3D49": HostResolution(hostname: "FE2747E1AD8D4D73", ipv6: ["fdeb:4242:50f2:0:4196:4612:d564:e897"]),
            "16C3CD113BB32929-00000000AA84AE6C": HostResolution(hostname: "fe2747e1ad8d4d73", ipv6: ["fdeb:4242:50f2:0:4196:4612:d564:e897"]),
            "F6571113A330F195-0000000026CD5DD8": HostResolution(hostname: "429133EA9AC93FD9"),
        ])
        #expect(nodes.map(\.hostname) == ["429133EA9AC93FD9", "FE2747E1AD8D4D73"])
        #expect(nodes[1].instances.count == 2)
        #expect(nodes[1].primaryAddress == "fdeb:4242:50f2:0:4196:4612:d564:e897")
    }

    // MARK: Režim párování (`_matterc._udp`)

    @Test func commissionableTXT() throws {
        let info = try #require(MatterCommissionable(txt: ["VP": "4447+8194", "DT": "21", "DN": " Okno ", "D": "3840", "CM": "2"]))
        #expect(info.vendorID == 4447)
        #expect(info.productID == 8194)
        #expect(info.deviceType == 21)
        #expect(info.deviceName == "Okno")
        #expect(MatterCommissionable(txt: ["VP": "4937"])?.productID == nil)
        #expect(MatterCommissionable(txt: ["D": "3840", "CM": "1"]) == nil)
    }

    @Test func registry() {
        let registry = MatterRegistry.shared
        #expect(registry.vendor(4447) == "Aqara")
        #expect(registry.product(vendorID: 1, productID: 257)?.deviceType == 114)
        #expect(MatterRegistry.deviceTypeName(0x0015) == "Kontaktní senzor")
        #expect(MatterRegistry.kind(forDeviceType: 0x0072) == .airConditioner)
        #expect(MatterRegistry.kind(forDeviceType: 0x0015) == nil)
    }

    @Test func commissionableJoinsOperationalByHostname() {
        let nodes = BonjourDiscovery.matterNodes(
            from: ["AAAA-01": HostResolution(hostname: "FE2747E1AD8D4D73", ipv6: ["fd00::1"])],
            commissionable: [
                "8F3A1C2B4D5E6F70": HostResolution(hostname: "fe2747e1ad8d4d73", ipv6: ["fd00::1"], txt: ["VP": "4447+8194", "DT": "21"]),
                "0011223344556677": HostResolution(hostname: "1111222233334444", txt: ["CM": "1"]),
            ]
        )
        // Záznam bez užitečných TXT se ignoruje, druhý se připojí k operačnímu podle hostname.
        #expect(nodes.count == 1)
        #expect(nodes[0].instances == ["AAAA-01"])
        #expect(nodes[0].commissionable?.vendorID == 4447)
    }

    // MARK: Přiřazení k IPv4 zařízením

    @Test func assignsNodesToIPv4Hosts() {
        let subnet = IPv4Subnet(address: IPv4("192.168.1.107")!, mask: IPv4("255.255.255.0")!)
        var homePod = DiscoveredHost(ip: IPv4("192.168.1.102")!)
        homePod.mac = homePodMAC
        var hosts = [homePod.ip: homePod]
        let nodes = [
            // Podle MAC v hostname.
            MatterNode(hostname: "A4D969123456", instances: ["F6571113A330F195-00000000B42431B7"], ipv6: ["fd21::1"]),
            // Podle sdílené IPv6 s border routerem.
            MatterNode(hostname: "B0B0B0B0B0B0", instances: ["F6571113A330F195-0000000000000001"], ipv6: ["fd21::2"]),
            // Vlastní IPv4 adresa (Wi-Fi zásuvka).
            MatterNode(hostname: "C0C0C0C0C0C0", instances: ["F6571113A330F195-0000000000000002"], ipv4: [IPv4("192.168.1.50")!]),
            // Thread – zůstane samostatně.
            MatterNode(hostname: "FE2747E1AD8D4D73", instances: ["F6571113A330F195-000000000FCD3D49"], ipv6: ["fdeb:4242:50f2::1"]),
        ]
        let remaining = NetworkScanner.assignMatterNodes(
            nodes, to: &hosts, ipv6ByIPv4: [homePod.ip: ["fd21::2"]], subnet: subnet
        )
        #expect(remaining.map(\.hostname) == ["FE2747E1AD8D4D73"])
        #expect(hosts[homePod.ip]?.services.filter { $0.type == "_matter._tcp" }.count == 2)
        #expect(hosts[IPv4("192.168.1.50")!]?.services.map(\.type) == ["_matter._tcp"])
        // Jméno instance `fabric-node` není „lidské“ jméno zařízení.
        #expect(hosts[IPv4("192.168.1.50")!]?.suggestedName == nil)
    }

    @Test func threadNetworkFromBorderRouter() {
        var host = DiscoveredHost(ip: IPv4("192.168.1.102")!)
        host.services = [BonjourService(name: "Obývací pokoj", type: "_meshcop._udp", txt: ["nn": "MyHome1226398360", "vn": "Apple", "mn": "BorderRouter"])]
        #expect(host.threadNetworks.map(\.name) == ["MyHome1226398360"])
        #expect(host.threadNetworks.first?.borderRouterVendor == "Apple")
    }

    // MARK: Ukládání

    func makeContext() throws -> ModelContext {
        let container = try ModelContainer(for: Device.self, PresenceEvent.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        return ModelContext(container)
    }

    func scan(_ nodes: [MatterNode], at date: Date) -> ScanResult {
        var gateway = DiscoveredHost(ip: IPv4("192.168.1.1")!)
        gateway.mac = gatewayMAC
        gateway.isGateway = true
        var borderRouter = DiscoveredHost(ip: IPv4("192.168.1.102")!)
        borderRouter.mac = homePodMAC
        borderRouter.services = [BonjourService(name: "Obývací pokoj", type: "_meshcop._udp", txt: ["nn": "MyHome"])]
        let network = LocalNetworkInfo(
            interface: "en0",
            address: IPv4("192.168.1.107")!,
            subnet: IPv4Subnet(address: IPv4("192.168.1.107")!, mask: IPv4("255.255.255.0")!),
            gateway: IPv4("192.168.1.1")!
        )
        return ScanResult(
            network: network, hosts: [gateway, borderRouter], startedAt: date, finishedAt: date,
            matterNodes: nodes, threadNetworks: borderRouter.threadNetworks
        )
    }

    func matterDevices(_ context: ModelContext) throws -> [Device] {
        try context.fetch(FetchDescriptor<Device>()).filter(\.isMatterNode)
    }

    @Test func storesThreadNodeAndKeepsIdentity() throws {
        let context = try makeContext()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let address = "fdeb:4242:50f2:0:4196:4612:d564:e897"

        let first = DeviceStore.apply(scan([
            MatterNode(hostname: "FE2747E1AD8D4D73", instances: ["AAAA-01", "BBBB-02"], ipv6: [address]),
        ], at: t0), to: context)
        #expect(first.newDeviceIDs.count == 3)
        let device = try #require(try matterDevices(context).first)
        #expect(device.isThread)
        #expect(device.kind == .smartHome)
        #expect(device.ipAddress == address)
        #expect(device.matterFabricCount == 2)
        #expect(device.threadNetworkName == "MyHome")
        #expect(device.displayName == "Thread zařízení 4D73")
        device.customName = "Senzor v ložnici"

        // Odebrán z jednoho fabricu, nový extended address → pořád stejné zařízení (podle instance).
        let second = DeviceStore.apply(scan([
            MatterNode(hostname: "1111222233334444", instances: ["AAAA-01"], ipv6: [address]),
        ], at: t0.addingTimeInterval(120)), to: context)
        #expect(second.newDeviceIDs.isEmpty)
        let devices = try matterDevices(context)
        #expect(devices.count == 1)
        #expect(devices.first?.customName == "Senzor v ložnici")
        #expect(devices.first?.matterHostname == "1111222233334444")
        #expect(devices.first?.matterInstances == ["AAAA-01"])

        // Záznam zmizel z mDNS → po dvou skenech offline.
        DeviceStore.apply(scan([], at: t0.addingTimeInterval(240)), to: context)
        #expect(try matterDevices(context).first?.isOnline == true)
        let gone = DeviceStore.apply(scan([], at: t0.addingTimeInterval(360)), to: context)
        #expect(gone.wentOffline == [device.id])

        let back = DeviceStore.apply(scan([
            MatterNode(hostname: "1111222233334444", instances: ["AAAA-01"], ipv6: [address]),
        ], at: t0.addingTimeInterval(480)), to: context)
        #expect(back.cameOnline == [device.id])
    }

    @Test func keepsPairingInfoAfterPairingEnds() throws {
        let context = try makeContext()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let info = MatterCommissionable(vendorID: 4447, productID: nil, deviceType: 0x0015)
        DeviceStore.apply(scan([
            MatterNode(hostname: "FE2747E1AD8D4D73", instances: ["AAAA-01"], ipv6: ["fd00::1"], commissionable: info),
        ], at: t0), to: context)
        DeviceStore.apply(scan([
            MatterNode(hostname: "FE2747E1AD8D4D73", instances: ["AAAA-01"], ipv6: ["fd00::1"]),
        ], at: t0.addingTimeInterval(120)), to: context)
        let device = try #require(try matterDevices(context).first)
        #expect(device.vendor == "Aqara")
        #expect(device.displayName == "Kontaktní senzor 4D73")
        #expect(device.subtitle == "Matter přes Thread · Aqara")
    }

    @Test func pairingInfoRefinesIPv4Device() throws {
        let context = try makeContext()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var result = scan([], at: t0)
        var ac = DiscoveredHost(ip: IPv4("192.168.1.60")!)
        ac.mac = MACAddress("10:20:30:40:50:60")!
        ac.services = [BonjourService(name: "AAAA-05", type: "_matter._tcp", txt: [:])]
        ac.matterInfo = MatterCommissionable(vendorID: 1, productID: 257)
        result = ScanResult(network: result.network, hosts: result.hosts + [ac], startedAt: t0, finishedAt: t0)
        DeviceStore.apply(result, to: context)
        let device = try #require(try context.fetch(FetchDescriptor<Device>()).first { $0.ipAddress == "192.168.1.60" })
        #expect(device.kind == .airConditioner)
        #expect(device.modelDescription == "CS/CU-HU18ZKY")
        #expect(device.matterVendorName == "Panasonic")
    }

    @Test func doesNotMergeWithIPv4Devices() throws {
        let context = try makeContext()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        DeviceStore.apply(scan([
            MatterNode(hostname: "FE2747E1AD8D4D73", instances: ["AAAA-01"], ipv6: ["fd00::1"]),
            MatterNode(hostname: "429133EA9AC93FD9", instances: ["AAAA-02"], ipv6: ["fd00::2"]),
        ], at: t0), to: context)
        let all = try context.fetch(FetchDescriptor<Device>())
        #expect(all.count == 4)
        #expect(try matterDevices(context).count == 2)
        #expect(all.first { $0.ipAddress == "192.168.1.102" }?.threadNetworkName == "MyHome")
    }
}
