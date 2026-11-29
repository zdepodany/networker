import Foundation
import Testing
@testable import NetworkerCore

@Suite("Wi-Fi sítě v dosahu")
struct WiFiTests {
    private func ap(_ mac: String, _ ssid: String?, _ rssi: Int, band: WiFiBand = .ghz5, security: WiFiSecurity? = .wpa2) -> WiFiNetwork {
        WiFiNetwork(bssid: MACAddress(mac)!, ssid: ssid, rssi: rssi, channel: 36, band: band, security: security)
    }

    @Test func signalLevelScale() {
        #expect(WiFiNetwork.signalLevel(rssi: -30) == 10)
        #expect(WiFiNetwork.signalLevel(rssi: -20) == 10)
        #expect(WiFiNetwork.signalLevel(rssi: -48) == 7)
        #expect(WiFiNetwork.signalLevel(rssi: -63) == 5)
        #expect(WiFiNetwork.signalLevel(rssi: -72) == 3)
        #expect(WiFiNetwork.signalLevel(rssi: -86) == 1)
        #expect(WiFiNetwork.signalLevel(rssi: -90) == 0)
        #expect(WiFiNetwork.signalLevel(rssi: -100) == 0)
    }

    @Test func signalQuality() {
        #expect(SignalQuality(rssi: -50) == .excellent)
        #expect(SignalQuality(rssi: -67) == .good)
        #expect(SignalQuality(rssi: -70) == .weak)
        #expect(SignalQuality(rssi: -80) == .veryWeak)
    }

    @Test func emptySSIDIsHidden() {
        #expect(ap("aa:bb:cc:00:00:01", "", -50).ssid == nil)
    }

    @Test func groupsBySSIDStrongestFirst() {
        let groups = WiFiNetworkGroup.group([
            ap("aa:bb:cc:00:00:01", "Doma", -70, band: .ghz2),
            ap("aa:bb:cc:00:00:02", "Doma", -50),
            ap("11:22:33:00:00:01", "Soused", -60),
            ap("11:22:33:00:00:02", nil, -40),
            ap("11:22:33:00:00:03", nil, -80),
        ])
        #expect(groups.map(\.ssid) == [nil, "Doma", "Soused"])
        #expect(groups[0].accessPoints.count == 2)
        #expect(groups[1].strongest.rssi == -50)
        #expect(groups[1].bands == [.ghz2, .ghz5])
    }

    @Test func pinnedGroupFirst() {
        let groups = WiFiNetworkGroup.group([
            ap("aa:bb:cc:00:00:01", "Doma", -75),
            ap("11:22:33:00:00:01", "Soused", -45),
        ], pinned: MACAddress("aa:bb:cc:00:00:01"))
        #expect(groups.first?.ssid == "Doma")
    }

    @Test func duplicateBSSIDKeepsStronger() {
        let groups = WiFiNetworkGroup.group([ap("aa:bb:cc:00:00:01", "Doma", -70), ap("aa:bb:cc:00:00:01", "Doma", -60)])
        #expect(groups.first?.accessPoints.map(\.rssi) == [-60])
    }

    @Test func weakestSecurityWins() {
        let group = WiFiNetworkGroup.group([
            ap("aa:bb:cc:00:00:01", "Kavárna", -50, security: .wpa2),
            ap("aa:bb:cc:00:00:02", "Kavárna", -60, security: .open),
        ])[0]
        #expect(group.weakestSecurity == .open)
    }

    @Test func historyTrimsAndMergesGroup() {
        let a = MACAddress("aa:bb:cc:00:00:01")!
        let b = MACAddress("aa:bb:cc:00:00:02")!
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        var history = WiFiSignalHistory(window: 60)
        history.record([ap("aa:bb:cc:00:00:01", "Doma", -70), ap("aa:bb:cc:00:00:02", "Doma", -60)], at: t0)
        history.record([ap("aa:bb:cc:00:00:01", "Doma", -55)], at: t0.addingTimeInterval(30))
        #expect(history.samples(for: [a, b]).map(\.rssi) == [-60, -55])

        history.record([ap("aa:bb:cc:00:00:01", "Doma", -50)], at: t0.addingTimeInterval(90))
        #expect(history.samples(for: a).map(\.rssi) == [-55, -50])
        #expect(history.samples(for: b).isEmpty)
    }

    @Test func vendorOfLocallyAdministeredBSSID() {
        // TP-Link 30:68:93 – virtuální AP s bitem lokální administrace.
        let real = WiFiNetwork(bssid: MACAddress("30:68:93:9c:47:52")!, ssid: "x", rssi: -50, channel: 1, band: .ghz2)
        let virtual = WiFiNetwork(bssid: MACAddress("32:68:93:9c:47:52")!, ssid: "x", rssi: -50, channel: 1, band: .ghz2)
        #expect(real.vendor != nil)
        #expect(virtual.vendor == real.vendor)
    }

    @Test func standardOrdering() {
        #expect(WiFiStandard.wifi6 < .wifi6E)
        #expect(WiFiStandard.wifi6E < .wifi7)
        #expect([WiFiStandard.wifi5, .wifi7, .wifi4].max() == .wifi7)
    }
}
