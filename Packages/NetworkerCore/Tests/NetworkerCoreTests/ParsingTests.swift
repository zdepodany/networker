import Foundation
import Testing
@testable import NetworkerCore

@Suite("Parsování a pomocné typy")
struct ParsingTests {
    @Test func ipv4RoundTrip() throws {
        let ip = try #require(IPv4("192.168.1.107"))
        #expect(ip.description == "192.168.1.107")
        #expect(ip.lastOctet == 107)
        #expect(IPv4("256.1.1.1") == nil)
        #expect(IPv4("1.2.3") == nil)
    }

    @Test func subnetHosts() throws {
        let subnet = IPv4Subnet(address: try #require(IPv4("192.168.1.107")), mask: try #require(IPv4("255.255.255.0")))
        #expect(subnet.description == "192.168.1.0/24")
        let hosts = subnet.hosts()
        #expect(hosts.count == 254)
        #expect(hosts.first?.description == "192.168.1.1")
        #expect(hosts.last?.description == "192.168.1.254")
        #expect(subnet.contains(try #require(IPv4("192.168.1.200"))))
        #expect(!subnet.contains(try #require(IPv4("192.168.2.1"))))
    }

    @Test func macParsing() throws {
        let mac = try #require(MACAddress("f0:9:d:5a:3c:10"))
        #expect(mac.description == "f0:09:0d:5a:3c:10")
        #expect(mac.ouiPrefix == "F0090D")
        #expect(!mac.isLocallyAdministered)
        #expect(try #require(MACAddress("92:54:ec:1a:2b:3c")).isLocallyAdministered)
    }

    @Test func arpParsing() {
        let output = """
        ? (192.168.1.1) at f0:9:d:5a:3c:10 on en0 ifscope [ethernet]
        ? (192.168.1.107) at 92:54:ec:1a:2b:3c on en0 ifscope permanent [ethernet]
        ? (192.168.1.50) at (incomplete) on en0 ifscope [ethernet]
        ? (192.168.1.255) at ff:ff:ff:ff:ff:ff on en0 ifscope [ethernet]
        ? (224.0.0.251) at 1:0:5e:0:0:fb on en0 ifscope permanent [ethernet]
        """
        let entries = ARPTable.parse(output)
        #expect(entries.count == 2)
        #expect(entries[0].ip.description == "192.168.1.1")
        #expect(entries[1].isLocal)
    }

    @Test func arpFreshness() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let ip = try #require(IPv4("192.168.1.50"))
        let mac = try #require(MACAddress("a4:83:e7:11:22:33"))
        func entry(confirmedAgo: TimeInterval) -> ARPEntry {
            var e = ARPEntry(ip: ip, mac: mac, interface: "en0", isLocal: false)
            e.lastConfirmed = now.addingTimeInterval(-confirmedAgo)
            e.expiresAt = e.lastConfirmed!.addingTimeInterval(1200)
            return e
        }
        // Zařízení právě odpovědělo na ARP dotaz.
        #expect(entry(confirmedAgo: 3).isFresh(maxAge: 300, now: now))
        // Zařízení odešlo před 15 minutami – záznam ještě platí, ale je zastaralý.
        #expect(!entry(confirmedAgo: 900).isFresh(maxAge: 300, now: now))
        // Vypršelý záznam.
        #expect(!entry(confirmedAgo: 1300).isFresh(maxAge: 300, now: now))
        // Trvalý záznam bez expirace.
        #expect(ARPEntry(ip: ip, mac: mac, interface: "en0", isLocal: true).isFresh(maxAge: 300, now: now))
    }

    @Test func routeParsing() {
        let output = """
           route to: default
        destination: default
               mask: default
            gateway: 192.168.1.1
          interface: en0
        """
        let route = LocalNetwork.parseRoute(output)
        #expect(route.gateway?.description == "192.168.1.1")
        #expect(route.interface == "en0")
    }

    @Test func icmpChecksumAndReply() {
        // Kontrolní součet paketu včetně správného součtu musí vyjít 0.
        var packet: [UInt8] = [8, 0, 0, 0, 0x12, 0x34, 0x00, 0x01, 1, 2, 3]
        let sum = ICMPPinger.checksum(packet)
        packet[2] = UInt8(sum >> 8); packet[3] = UInt8(sum & 0xFF)
        #expect(ICMPPinger.checksum(packet) == 0)

        var reply = [UInt8](repeating: 0, count: 28)
        reply[0] = 0x45 // IPv4, IHL 5
        reply[24] = 0x12; reply[25] = 0x34; reply[26] = 0x00; reply[27] = 0x07
        #expect(ICMPPinger.parseEchoReply(reply, length: reply.count) == .init(identifier: 0x1234, sequence: 7))
    }

    @Test func ssdpParsing() {
        let headers = SSDPDiscovery.parseHeaders("HTTP/1.1 200 OK\r\nLOCATION: http://192.168.1.1:1900/igd.xml\r\nSERVER: Linux UPnP/1.0\r\n\r\n")
        #expect(headers["location"] == "http://192.168.1.1:1900/igd.xml")
        let info = SSDPDiscovery.parseDescription("<root><device><friendlyName> Obývák TV </friendlyName><manufacturer>Samsung</manufacturer></device></root>")
        #expect(info.friendlyName == "Obývák TV")
        #expect(info.manufacturer == "Samsung")
    }

    @Test func vendorLookup() throws {
        #expect(VendorDatabase.shared.vendor(for: try #require(MACAddress("c4:f7:c1:6d:19:7b"))) == "Apple")
        #expect(VendorDatabase.shared.vendor(for: try #require(MACAddress("92:54:ec:1a:2b:3c"))) == nil)
        #expect(VendorDatabase.prettify("Samsung Electronics Co.,Ltd") == "Samsung Electronics")
        // MA-S (36 bit) uvnitř bloku 70:B3:D5 registrovaného IEEE – musí vyhrát nejdelší prefix.
        #expect(VendorDatabase.shared.vendor(for: try #require(MACAddress("70:b3:d5:00:10:01"))) == "SOREDI touch systems")
        // MA-M (28 bit).
        #expect(VendorDatabase.shared.vendor(for: try #require(MACAddress("00:55:da:01:02:03"))) == "Shinko Technos co.,ltd.")
    }

    @Test func appleModelNames() {
        #expect(AppleModels.shared.name(for: "MacBookPro18,3") == "MacBook Pro (14-inch, 2021)")
        #expect(AppleModels.shared.name(for: "AudioAccessory5,1") == "HomePod mini")
        #expect(AppleModels.shared.name(for: "Neznámý1,1") == nil)
    }

    @Test func txtModelsAndHomeKitCategory() throws {
        var printer = DiscoveredHost(ip: try #require(IPv4("192.168.1.60")))
        printer.services = [BonjourService(name: "Tiskárna", type: "_ipp._tcp", txt: ["product": "(HP LaserJet Pro M404dn)"])]
        #expect(printer.modelIdentifier == "HP LaserJet Pro M404dn")

        var nest = DiscoveredHost(ip: try #require(IPv4("192.168.1.61")))
        nest.services = [BonjourService(name: "Kuchyň", type: "_googlecast._tcp", txt: ["md": "Google Nest Mini", "fn": "Kuchyň"])]
        #expect(DeviceClassifier.classify(nest) == .speaker)

        var camera = DiscoveredHost(ip: try #require(IPv4("192.168.1.62")))
        camera.services = [BonjourService(name: "Vchod", type: "_hap._tcp", txt: ["ci": "17"])]
        #expect(camera.homeKitCategory == 17)
        #expect(DeviceClassifier.classify(camera) == .camera)
    }

    @Test func classification() throws {
        var host = DiscoveredHost(ip: try #require(IPv4("192.168.1.50")))
        host.services = [BonjourService(name: "Obývák", type: "_airplay._tcp", txt: ["model": "AppleTV11,1"])]
        #expect(DeviceClassifier.classify(host) == .tv)
        #expect(host.suggestedName == "Obývák")

        var console = DiscoveredHost(ip: try #require(IPv4("192.168.1.114")))
        console.vendor = "Sony Interactive Entertainment"
        #expect(DeviceClassifier.classify(console) == .gameConsole)

        var aircon = DiscoveredHost(ip: try #require(IPv4("192.168.1.195")))
        aircon.vendor = "GREE ELECTRIC APPLIANCES, INC. OF ZHUHAI"
        #expect(DeviceClassifier.classify(aircon) == .airConditioner)

        var doorbell = DiscoveredHost(ip: try #require(IPv4("192.168.1.171")))
        doorbell.vendor = "Hangzhou Ezviz Software"
        #expect(DeviceClassifier.classify(doorbell) == .camera)
    }
}

/// Živý test proti skutečné síti: `NETWORKER_LIVE=1 swift test --filter LiveScan`
@Suite("LiveScan", .enabled(if: ProcessInfo.processInfo.environment["NETWORKER_LIVE"] == "1"))
struct LiveScanTests {
    @Test func scanLocalNetwork() async throws {
        let result = try #require(await NetworkScanner().scan())
        print("Síť: \(result.network.subnet), brána: \(result.network.gateway?.description ?? "-"), trvání: \(String(format: "%.1f", result.finishedAt.timeIntervalSince(result.startedAt))) s")
        for host in result.hosts {
            let latency = host.latency.map { String(format: "%.1f ms", $0.milliseconds) } ?? "—"
            print("\(host.ip.description.padding(toLength: 15, withPad: " ", startingAt: 0)) \((host.mac?.description ?? "-").padding(toLength: 17, withPad: " ", startingAt: 0)) \(latency.padding(toLength: 9, withPad: " ", startingAt: 0)) \(DeviceClassifier.classify(host).label.padding(toLength: 16, withPad: " ", startingAt: 0)) \(host.suggestedName ?? "") | \(host.vendor ?? "") | \(host.services.map(\.type).joined(separator: ","))")
        }
        #expect(!result.hosts.isEmpty)
    }
}
