import NetworkerCore
import SwiftUI

extension DeviceKind {
    var color: Color {
        switch self {
        case .router: .blue
        case .computer: .indigo
        case .phone: .teal
        case .tablet: .cyan
        case .watch: .yellow
        case .tv: .purple
        case .speaker: .pink
        case .gameConsole: .orange
        case .printer: .brown
        case .storage: Color(red: 0.45, green: 0.5, blue: 0.58)
        case .smartHome: .green
        case .airConditioner: Color(red: 0.3, green: 0.6, blue: 0.95)
        case .accessPoint: .mint
        case .extender: Color(red: 0.2, green: 0.62, blue: 0.7)
        case .camera: .red
        case .unknown: .gray
        }
    }

    var gradient: LinearGradient {
        LinearGradient(colors: [color.mix(with: .white, by: 0.15), color.mix(with: .black, by: 0.2)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

extension ConnectionStatus {
    var color: Color {
        switch self {
        case .unknown: .secondary
        case .online: .green
        case .degraded: .orange
        case .offline, .lanOnly: .red
        }
    }

    var symbol: String {
        switch self {
        case .unknown: "circle.dotted"
        case .online: "checkmark.circle.fill"
        case .degraded: "exclamationmark.triangle.fill"
        case .offline: "wifi.slash"
        case .lanOnly: "globe.badge.chevron.backward"
        }
    }

    var menuBarSymbol: String {
        switch self {
        case .unknown: "network"
        case .online: "network"
        case .degraded: "exclamationmark.triangle"
        case .offline, .lanOnly: "network.slash"
        }
    }
}

/// Lidské názvy Bonjour služeb.
enum ServiceNames {
    static func label(for type: String) -> String {
        let map: [String: String] = [
            "_airplay._tcp": "AirPlay", "_raop._tcp": "AirPlay audio", "_companion-link._tcp": "Apple Companion",
            "_apple-mobdev2._tcp": "Apple zařízení (sync)", "_hap._tcp": "HomeKit", "_hap._udp": "HomeKit (Thread)",
            "_matter._tcp": "Matter", "_matterc._udp": "Matter (párování)", "_meshcop._udp": "Thread border router", "_sleep-proxy._udp": "Bonjour Sleep Proxy",
            "_googlecast._tcp": "Chromecast", "_spotify-connect._tcp": "Spotify Connect", "_sonos._tcp": "Sonos",
            "_amzn-wplay._tcp": "Amazon Fire TV", "_androidtvremote2._tcp": "Android TV",
            "_ipp._tcp": "Tisk (IPP)", "_ipps._tcp": "Tisk (IPPS)", "_printer._tcp": "Tisk (LPD)", "_pdl-datastream._tcp": "Tisk (RAW)",
            "_scanner._tcp": "Skener", "_uscan._tcp": "Skener (eSCL)", "_smb._tcp": "Sdílení souborů (SMB)",
            "_afpovertcp._tcp": "Sdílení souborů (AFP)", "_nfs._tcp": "NFS", "_ssh._tcp": "SSH", "_sftp-ssh._tcp": "SFTP",
            "_rfb._tcp": "Sdílení obrazovky", "_http._tcp": "Web", "_https._tcp": "Web (HTTPS)", "_workstation._tcp": "Pracovní stanice",
            "_adisk._tcp": "Time Machine", "_airport._tcp": "AirPort",
        ]
        return map[type] ?? type
    }
}

extension Double {
    var latencyText: String {
        self < 1 ? "<1 ms" : String(format: self < 10 ? "%.1f ms" : "%.0f ms", self)
    }
}

extension SignalQuality {
    var color: Color {
        switch self {
        case .excellent: .green
        case .good: Color(red: 0.86, green: 0.7, blue: 0.0)
        case .weak: .orange
        case .veryWeak: .red
        }
    }
}
