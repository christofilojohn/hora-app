import CoreLocation
import Foundation
import Observation

/// One location reading, as plain values.
nonisolated struct LocationFix: Sendable, Equatable {
    var latitude: Double
    var longitude: Double
    /// Horizontal accuracy in metres (the radius iOS is confident about).
    var accuracy: Double
}

/// What Hora may do with location right now.
nonisolated enum LocationAccess: Sendable, Equatable {
    case notDetermined
    case denied
    case restricted
    /// When In Use, with Precise Location on.
    case allowed
    /// When In Use, but Precise Location is off: readings are kilometres wide, too coarse
    /// to tell one place from the next.
    case approximateOnly

    var isAllowed: Bool { self == .allowed || self == .approximateOnly }
}

/// Why a reading couldn't be used.
nonisolated enum LocationProblem: Error, Sendable, Equatable {
    case notDetermined
    case denied
    case restricted
    case approximateOnly
    /// A reading came back, but too uncertain to place.
    case imprecise
    /// No reading in time (or Core Location failed).
    case unavailable
}

/// Where readings come from: Core Location on a device, a script in tests and screenshots.
protocol LocationProvider: AnyObject {
    var access: LocationAccess { get }
    /// Called whenever access changes (the user answered the prompt, or changed it in iOS Settings).
    var onAccessChange: ((LocationAccess) -> Void)? { get set }
    /// Asks for When In Use if it hasn't been asked yet; returns the access afterwards.
    func requestAccess() async -> LocationAccess
    /// One reading (the best one within `timeout`), or nil.
    func requestFix(timeout: Duration) async -> LocationFix?
}

/// Optional place learning. When In Use only; a single reading when a session starts or
/// when you look at or add a place, never continuous tracking. Coordinates are only ever
/// compared against the user's own places on the device.
@Observable
final class LocationService {
    private(set) var access: LocationAccess

    @ObservationIgnored private let provider: any LocationProvider

    init(provider: (any LocationProvider)? = nil) {
        let provider = provider ?? CoreLocationProvider()
        self.provider = provider
        access = provider.access
        provider.onAccessChange = { [weak self] in self?.access = $0 }
    }

    var isAuthorized: Bool { access.isAllowed }

    var statusText: String {
        switch access {
        case .allowed: "While using the app"
        case .approximateOnly: "While using · Precise off"
        case .denied: "Not allowed"
        case .restricted: "Restricted"
        case .notDetermined: "Not asked yet"
        }
    }

    /// Asks for When In Use if it hasn't been asked yet. True if location may be used.
    func requestPermission() async -> Bool {
        access = provider.access
        if access == .notDetermined { access = await provider.requestAccess() }
        return isAuthorized
    }

    /// One usable reading. With `askIfNeeded`, the permission prompt comes first when it
    /// hasn't been answered yet; otherwise not-asked-yet is reported as a problem.
    func reading(askIfNeeded: Bool, timeout: Duration = .seconds(10)) async -> Result<LocationFix, LocationProblem> {
        access = provider.access
        if access == .notDetermined {
            guard askIfNeeded else { return .failure(.notDetermined) }
            access = await provider.requestAccess()
        }
        switch access {
        case .notDetermined: return .failure(.notDetermined)
        case .denied: return .failure(.denied)
        case .restricted: return .failure(.restricted)
        case .approximateOnly: return .failure(.approximateOnly)
        case .allowed: break
        }
        guard let fix = await provider.requestFix(timeout: timeout) else { return .failure(.unavailable) }
        guard PlaceClusterer.isUsable(accuracy: fix.accuracy) else { return .failure(.imprecise) }
        return .success(fix)
    }
}

/// Core Location. Readings use `startUpdatingLocation` for a few seconds rather than
/// `requestLocation`, so the first coarse (cell/cached) answer can be bettered: it stops at
/// the first fresh reading within 100 m, or at the timeout with the best one seen.
final class CoreLocationProvider: NSObject, LocationProvider, CLLocationManagerDelegate {
    var onAccessChange: ((LocationAccess) -> Void)?

    private let manager = CLLocationManager()
    private var fixWaiters: [CheckedContinuation<LocationFix?, Never>] = []
    private var authWaiters: [CheckedContinuation<LocationAccess, Never>] = []
    private var best: LocationFix?
    private var timeoutTask: Task<Void, Never>?

    /// Good enough to stop early.
    private static let goodAccuracy = 100.0

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    var access: LocationAccess { Self.access(manager.authorizationStatus, manager.accuracyAuthorization) }

    nonisolated static func access(_ status: CLAuthorizationStatus, _ accuracy: CLAccuracyAuthorization) -> LocationAccess {
        switch status {
        case .notDetermined: .notDetermined
        case .denied: .denied
        case .restricted: .restricted
        case .authorizedWhenInUse, .authorizedAlways: accuracy == .reducedAccuracy ? .approximateOnly : .allowed
        @unknown default: .denied
        }
    }

    func requestAccess() async -> LocationAccess {
        guard access == .notDetermined else { return access }
        return await withCheckedContinuation { cont in
            authWaiters.append(cont)
            if authWaiters.count == 1 { manager.requestWhenInUseAuthorization() }
        }
    }

    func requestFix(timeout: Duration) async -> LocationFix? {
        guard access.isAllowed else { return nil }
        return await withCheckedContinuation { cont in
            fixWaiters.append(cont)
            guard fixWaiters.count == 1 else { return }
            best = nil
            manager.startUpdatingLocation()
            timeoutTask = Task { [weak self] in
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled, let self else { return }
                self.finish(with: self.best)
            }
        }
    }

    private func consider(_ fixes: [LocationFix]) {
        guard !fixWaiters.isEmpty else { return }
        for fix in fixes where best == nil || fix.accuracy < best!.accuracy { best = fix }
        if let best, best.accuracy <= Self.goodAccuracy { finish(with: best) }
    }

    private func finish(with fix: LocationFix?) {
        manager.stopUpdatingLocation()
        timeoutTask?.cancel()
        timeoutTask = nil
        best = nil
        let waiters = fixWaiters
        fixWaiters.removeAll()
        waiters.forEach { $0.resume(returning: fix) }
    }

    private func accessChanged(_ new: LocationAccess) {
        onAccessChange?(new)
        if !new.isAllowed, !fixWaiters.isEmpty { finish(with: nil) }
        guard new != .notDetermined else { return }
        let waiters = authWaiters
        authWaiters.removeAll()
        waiters.forEach { $0.resume(returning: new) }
    }

    // MARK: CLLocationManagerDelegate (called on the main run loop, declared nonisolated)

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // Fresh readings only: a cached fix from somewhere else would file the session there.
        let fixes = locations
            .filter { $0.horizontalAccuracy >= 0 && abs($0.timestamp.timeIntervalSinceNow) < 60 }
            .map { LocationFix(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude, accuracy: $0.horizontalAccuracy) }
        Task { @MainActor in self.consider(fixes) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        // "Location unknown" is transient: Core Location keeps trying until the timeout.
        let transient = (error as? CLError)?.code == .locationUnknown
        Task { @MainActor in
            if !transient { self.finish(with: self.best) }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let new = Self.access(manager.authorizationStatus, manager.accuracyAuthorization)
        Task { @MainActor in self.accessChanged(new) }
    }
}

#if DEBUG
/// A scripted location for tests and screenshots (`-simulateLocation`). Never touches Core
/// Location, so no system prompt appears; a "not asked yet" script grants on request.
final class SimulatedLocationProvider: LocationProvider {
    var access: LocationAccess
    var fix: LocationFix?
    /// What `requestAccess` turns `.notDetermined` into.
    var grantOnRequest: LocationAccess
    var onAccessChange: ((LocationAccess) -> Void)?
    private(set) var accessRequests = 0
    private(set) var fixRequests = 0

    init(access: LocationAccess = .allowed, fix: LocationFix? = nil, grantOnRequest: LocationAccess = .allowed) {
        self.access = access
        self.fix = fix
        self.grantOnRequest = grantOnRequest
    }

    func requestAccess() async -> LocationAccess {
        accessRequests += 1
        if access == .notDetermined {
            access = grantOnRequest
            onAccessChange?(access)
        }
        return access
    }

    func requestFix(timeout: Duration) async -> LocationFix? {
        fixRequests += 1
        return access.isAllowed ? fix : nil
    }

    /// `-simulateLocation <lat>,<lon>` (allowed, 20 m accuracy) or one of `notDetermined`,
    /// `denied`, `restricted`, `approximate`, `unavailable`, `imprecise`.
    static func fromLaunchArguments(_ args: [String]) -> SimulatedLocationProvider? {
        guard let i = args.firstIndex(of: "-simulateLocation"), i + 1 < args.count else { return nil }
        let value = args[i + 1]
        switch value {
        case "notDetermined": return SimulatedLocationProvider(access: .notDetermined, fix: LocationFix(latitude: 52.5180, longitude: 13.3930, accuracy: 20))
        case "denied": return SimulatedLocationProvider(access: .denied)
        case "restricted": return SimulatedLocationProvider(access: .restricted)
        case "approximate": return SimulatedLocationProvider(access: .approximateOnly)
        case "unavailable": return SimulatedLocationProvider(access: .allowed, fix: nil)
        case "imprecise": return SimulatedLocationProvider(access: .allowed, fix: LocationFix(latitude: 52.52, longitude: 13.405, accuracy: 1500))
        default:
            let parts = value.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count == 2 else { return nil }
            return SimulatedLocationProvider(access: .allowed, fix: LocationFix(latitude: parts[0], longitude: parts[1], accuracy: 20))
        }
    }
}
#endif
