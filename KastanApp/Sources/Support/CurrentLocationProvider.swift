import CoreLocation
import Foundation

/// A transport-search coordinate detached from Core Location's reference types.
struct CurrentLocationCoordinate: Equatable, Sendable {
    let latitude: Double
    let longitude: Double
}

/// Describes actionable reasons why Kaštan could not fill a search field from the Mac's location.
enum CurrentLocationError: Error, Equatable {
    case servicesDisabled
    case permissionDenied
    case unavailable
    case requestInProgress
}

/// Supplies one current WGS-84 coordinate when the user explicitly requests it.
@MainActor
protocol CurrentLocationProviding {
    func currentLocation() async throws -> CurrentLocationCoordinate
    func cancelCurrentLocation()
}

/// Requests Core Location only when the user asks for their location and stops after one result.
@MainActor
final class SystemCurrentLocationProvider: NSObject, CurrentLocationProviding, @preconcurrency CLLocationManagerDelegate {
    private var manager: CLLocationManager?
    private var continuation: CheckedContinuation<CurrentLocationCoordinate, Error>?
    private var timeout: Task<Void, Never>?
    private var requestedCoordinate = false

    func currentLocation() async throws -> CurrentLocationCoordinate {
        guard continuation == nil else {
            throw CurrentLocationError.requestInProgress
        }
        guard CLLocationManager.locationServicesEnabled() else {
            throw CurrentLocationError.servicesDisabled
        }

        let manager = CLLocationManager()
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        return try await withCheckedThrowingContinuation { continuation in
            self.manager = manager
            self.continuation = continuation
            timeout = Task { [weak self, weak manager] in
                do {
                    try await Task.sleep(for: .seconds(20))
                } catch {
                    return
                }
                guard let self, let manager, self.manager === manager else { return }
                finish(with: .failure(CurrentLocationError.unavailable))
            }
            manager.delegate = self
            continueRequest(with: manager)
        }
    }

    func cancelCurrentLocation() {
        finish(with: .failure(CancellationError()))
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard manager === self.manager else { return }
        continueRequest(with: manager)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard manager === self.manager else { return }
        guard let location = locations.last else {
            finish(with: .failure(CurrentLocationError.unavailable))
            return
        }

        finish(with: .success(CurrentLocationCoordinate(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude
        )))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard manager === self.manager else { return }
        finish(with: .failure(CurrentLocationError.unavailable))
    }

    private func continueRequest(with manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            guard !requestedCoordinate else { return }
            requestedCoordinate = true
            manager.requestLocation()
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            finish(with: .failure(CurrentLocationError.permissionDenied))
        @unknown default:
            finish(with: .failure(CurrentLocationError.unavailable))
        }
    }

    private func finish(with result: Result<CurrentLocationCoordinate, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        timeout?.cancel()
        timeout = nil
        manager?.delegate = nil
        manager?.stopUpdatingLocation()
        manager = nil
        requestedCoordinate = false
        continuation.resume(with: result)
    }
}

/// Gives location failures concise localized guidance instead of exposing Core Location internals.
enum CurrentLocationErrorPresentation {
    static func message(for error: Error) -> String {
        switch error as? CurrentLocationError {
        case .servicesDisabled:
            AppLocalization.string(
                "Location Services are turned off. Enable them in System Settings to use Current location."
            )
        case .permissionDenied:
            AppLocalization.string(
                "Location access was denied. Allow Kaštan to use your location in System Settings."
            )
        case .requestInProgress:
            AppLocalization.string("Kaštan is already determining your current location.")
        case .unavailable, nil:
            AppLocalization.string("Your current location could not be determined. Try again.")
        }
    }
}
