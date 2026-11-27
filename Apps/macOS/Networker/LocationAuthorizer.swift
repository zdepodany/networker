import CoreLocation
import Observation

/// Povolení Polohových služeb. Polohu samotnou nečteme – macOS ho vyžaduje, aby CoreWLAN
/// prozradil BSSID (identifikátor access pointu) a název Wi-Fi sítě.
@MainActor
@Observable
final class LocationAuthorizer: NSObject, CLLocationManagerDelegate {
    enum Access { case notDetermined, denied, granted }

    private(set) var access: Access = .notDetermined
    /// Zavolá se po každé změně povolení (např. aby se hned načetla Wi-Fi).
    @ObservationIgnored var onChange: ((Access) -> Void)?
    @ObservationIgnored private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        access = Self.map(manager.authorizationStatus)
    }

    func requestIfNeeded() {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            let access = Self.map(status)
            guard access != self.access else { return }
            self.access = access
            self.onChange?(access)
        }
    }

    private static func map(_ status: CLAuthorizationStatus) -> Access {
        switch status {
        case .notDetermined: .notDetermined
        case .authorizedAlways, .authorizedWhenInUse: .granted
        default: .denied
        }
    }
}
