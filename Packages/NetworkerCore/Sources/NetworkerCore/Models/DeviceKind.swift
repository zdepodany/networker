import Foundation

public enum DeviceKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case router
    case computer
    case phone
    case tablet
    case watch
    case tv
    case speaker
    case gameConsole
    case printer
    case storage
    case smartHome
    case airConditioner
    case accessPoint
    case extender
    case camera
    case unknown

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .router: "Router"
        case .computer: "Počítač"
        case .phone: "Telefon"
        case .tablet: "Tablet"
        case .watch: "Chytré hodinky"
        case .tv: "Televize"
        case .speaker: "Reproduktor"
        case .gameConsole: "Herní konzole"
        case .printer: "Tiskárna"
        case .storage: "Úložiště"
        case .smartHome: "Chytrá domácnost"
        case .airConditioner: "Klimatizace"
        case .accessPoint: "AP / switch"
        case .extender: "Extender Wi-Fi"
        case .camera: "Kamera"
        case .unknown: "Neznámé"
        }
    }

    /// SF Symbol.
    public var symbol: String {
        switch self {
        case .router: "wifi.router"
        case .computer: "laptopcomputer"
        case .phone: "iphone"
        case .tablet: "ipad"
        case .watch: "applewatch"
        case .tv: "tv"
        case .speaker: "hifispeaker"
        case .gameConsole: "gamecontroller"
        case .printer: "printer"
        case .storage: "externaldrive.connected.to.line.below"
        case .smartHome: "house"
        case .airConditioner: "air.conditioner.horizontal"
        case .accessPoint: "antenna.radiowaves.left.and.right"
        case .extender: "wifi"
        case .camera: "web.camera"
        case .unknown: "questionmark.circle"
        }
    }

    /// Síťová infrastruktura – na mapě tvoří vnitřní vrstvu mezi routerem a koncovými zařízeními.
    public var isInfrastructure: Bool {
        self == .accessPoint || self == .extender
    }

    /// Pořadí skupin na mapě a v seznamu.
    public var sortOrder: Int {
        Self.allCases.firstIndex(of: self) ?? 0
    }
}
