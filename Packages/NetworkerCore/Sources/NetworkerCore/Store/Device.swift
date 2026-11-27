import Foundation
import SwiftData

/// Trvale uložené zařízení. Identita = MAC adresa (pokud ji známe), jinak IP.
@Model
public final class Device {
    @Attribute(.unique) public var id: UUID
    /// Klíč sítě (MAC brány), aby se nemíchala zařízení z domova a z práce.
    public var networkKey: String
    public var macAddress: String?
    public var ipAddress: String
    /// Další IP adresy se stejnou MAC (např. zařízení s více IP).
    public var otherIPAddresses: [String]
    public var hostname: String?
    public var vendor: String?
    public var discoveredName: String?
    public var customName: String?
    public var modelIdentifier: String?
    public var kindRaw: String
    public var kindIsManual: Bool
    public var serviceTypes: [String]
    public var serviceNames: [String]
    public var upnpManufacturer: String?
    public var upnpModel: String?
    public var upnpServer: String?
    public var isGateway: Bool
    public var isThisDevice: Bool
    public var hasPrivateMAC: Bool
    /// Zařízení je připojené přes Wi-Fi extender a vidíme ho pod MAC adresou extenderu.
    /// Identita pak není MAC, ale tento klíč (`MAC|IP`). `nil` = běžné zařízení.
    public var extenderClientKey: String? = nil
    public var isOnline: Bool
    public var missedScans: Int
    public var lastLatencyMs: Double?
    public var firstSeen: Date
    public var lastSeen: Date
    /// Uživatel zařízení „zná“ (potvrdil ho) – nové neznámé zařízení se dá zvýraznit.
    public var isKnown: Bool
    public var notes: String
    /// Ruční umístění na mapě – posun od středu (routeru) v násobcích poloměru mapy,
    /// aby se rozložení přizpůsobilo velikosti okna. `nil` = automatické rozmístění.
    public var mapOffsetX: Double? = nil
    public var mapOffsetY: Double? = nil

    @Relationship(deleteRule: .cascade, inverse: \PresenceEvent.device)
    public var events: [PresenceEvent] = []

    public init(networkKey: String, ipAddress: String, macAddress: String?, now: Date = .now) {
        self.id = UUID()
        self.networkKey = networkKey
        self.ipAddress = ipAddress
        self.macAddress = macAddress
        self.otherIPAddresses = []
        self.kindRaw = DeviceKind.unknown.rawValue
        self.kindIsManual = false
        self.serviceTypes = []
        self.serviceNames = []
        self.isGateway = false
        self.isThisDevice = false
        self.hasPrivateMAC = false
        self.isOnline = true
        self.missedScans = 0
        self.firstSeen = now
        self.lastSeen = now
        self.isKnown = false
        self.notes = ""
    }

    public var isBehindExtender: Bool { extenderClientKey != nil }

    /// Ruční pozice na mapě (posun od středu v násobcích poloměru), pokud ji uživatel nastavil.
    public var mapOffset: CGPoint? {
        get {
            guard let mapOffsetX, let mapOffsetY else { return nil }
            return CGPoint(x: mapOffsetX, y: mapOffsetY)
        }
        set {
            mapOffsetX = newValue.map { Double($0.x) }
            mapOffsetY = newValue.map { Double($0.y) }
        }
    }

    public var kind: DeviceKind {
        get { DeviceKind(rawValue: kindRaw) ?? .unknown }
        set { kindRaw = newValue.rawValue }
    }

    public var displayName: String {
        if let customName, !customName.isEmpty { return customName }
        if isThisDevice { return discoveredName ?? "Tento Mac" }
        if isGateway {
            if let discoveredName, !discoveredName.isEmpty { return discoveredName.replacingOccurrences(of: "_", with: " ") }
            return vendor.map { "Router \($0)" } ?? "Router"
        }
        if let discoveredName, !discoveredName.isEmpty { return discoveredName }
        if let vendor { return "\(vendor) zařízení" }
        return ipAddress
    }

    /// Podtitulek do seznamu – výrobce / model.
    public var subtitle: String {
        var parts: [String] = []
        if isBehindExtender { parts.append("Přes extender") }
        else if let vendor { parts.append(vendor) } else if hasPrivateMAC { parts.append("Soukromá MAC adresa") }
        if let modelDescription { parts.append(modelDescription) }
        return parts.joined(separator: " · ")
    }

    /// Čitelný název modelu – Apple identifier přeložený na marketingový název.
    public var modelDescription: String? {
        if let upnpModel, !upnpModel.isEmpty { return upnpModel }
        guard let modelIdentifier else { return nil }
        return AppleModels.shared.name(for: modelIdentifier) ?? modelIdentifier
    }

    /// Číselné řazení IP adres.
    public var ipSortKey: UInt32 { IPv4(ipAddress)?.value ?? .max }

    public var sortedEvents: [PresenceEvent] {
        events.sorted { $0.date > $1.date }
    }
}

@Model
public final class PresenceEvent {
    public var date: Date
    public var isOnline: Bool
    public var ipAddress: String
    public var device: Device?

    public init(date: Date, isOnline: Bool, ipAddress: String) {
        self.date = date
        self.isOnline = isOnline
        self.ipAddress = ipAddress
    }
}
