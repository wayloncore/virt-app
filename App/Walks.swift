import CoreLocation
import CoreMotion
import Foundation
import VirtCore

/// A walk's sensors (Dec 2026, docs/next-native.md section 1; the rules are VirtCore's WalkBoard): Core Location for
/// distance, the pedometer for steps. Started only from the page's `walk.start` (a tap), and asked for location
/// When In Use the first time. With the phone locked it keeps going through the `location` background mode
/// (`allowsBackgroundLocationUpdates`, the blue indicator shown) and a `CLBackgroundActivitySession`.
///
/// Every callback goes to the Engine on the main actor, the way the rest of the app hands work over
/// (`Task { @MainActor in ... }`); the board drops a fix that arrives out of order, so their order doesn't matter.
/// The fixes go only to the Engine and the walk file on this phone. Nothing here is ever logged.
///
/// The test build's `-uitest-walk` feeds made-up fixes instead (a straight walk north at 1.4 m/s), with no
/// permission asked.
final class WalkTracker: NSObject, CLLocationManagerDelegate {
    enum Permission { case notAsked, allowed, denied }

    private let manager = CLLocationManager()
    private let pedometer = CMPedometer()
    private var session: CLBackgroundActivitySession?
    private var counting = false
    private var fixture: Timer?
    private var fixtureStart = Date()
    private let testing: Bool
    /// The made-up walk's speed in meters a second: 1.4, or VIRT_WALK_SPEED (the walk-or-run test runs faster, so a
    /// mile and its marker come in seconds).
    private let speed: Double

    override init() {
        #if DEBUG
        testing = ProcessInfo.processInfo.arguments.contains("-uitest-walk")
        speed = ProcessInfo.processInfo.environment["VIRT_WALK_SPEED"].flatMap(Double.init).map { min(max($0, 0.5), 6.9) } ?? 1.4
        #else
        testing = false
        speed = 1.4
        #endif
        super.init()
        manager.delegate = self
        manager.activityType = .fitness
        manager.desiredAccuracy = kCLLocationAccuracyBest
        // every fix, unfiltered: the board's own rules decide what counts (a distance filter here would hide the
        // noise the smoother needs to see, and cut corners)
        manager.distanceFilter = kCLDistanceFilterNone
        manager.pausesLocationUpdatesAutomatically = false
    }

    var permission: Permission {
        if testing { return .allowed }
        switch manager.authorizationStatus {
        case .notDetermined: return .notAsked
        case .authorizedWhenInUse, .authorizedAlways: return .allowed
        default: return .denied
        }
    }

    /// Starts measuring (asks for location the first time). Steps count from `since`, the walk's start, so a
    /// relaunch mid-walk catches up.
    func start(since: Date) {
        stop()
        if testing {
            // from the walk's own start, so a relaunch mid-walk carries on from where it was
            fixtureStart = since
            fixture = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.fixtureTick() }
            return
        }
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        session = CLBackgroundActivitySession()
        manager.startUpdatingLocation()
        if CMPedometer.isStepCountingAvailable() {
            counting = true
            pedometer.startUpdates(from: since) { data, _ in
                guard let data else { return }
                let n = data.numberOfSteps.intValue, at = data.endDate
                Task { @MainActor in Engine.shared.walkSteps(n, at: at) }
            }
        }
    }

    func stop() {
        fixture?.invalidate()
        fixture = nil
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        session?.invalidate()
        session = nil
        // only a pedometer this started: touching one that never started can bring up iOS's Motion question
        if counting { pedometer.stopUpdates() }
        counting = false
    }

    private func fixtureTick() {
        let t = Date().timeIntervalSince(fixtureStart)
        // -uitest-walk-rough stands in for Precise Location off: iOS's rough area only
        let rough = !precise
        let fix = WalkFix(latitude: 37.3349 + speed * t / 111_195.08, longitude: -122.0090, accuracy: rough ? 1_500 : 5, at: Date(),
                          speed: speed, speedAccuracy: 0.5, course: 0)
        let steps = Int(t * 2)
        Task { @MainActor in
            Engine.shared.walkFixes([fix])
            Engine.shared.walkSteps(steps)
        }
    }

    // MARK: - CLLocationManagerDelegate

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let fixes = locations.map { l in
            // iOS's Doppler speed and course, when it has them (negative means not known)
            WalkFix(latitude: l.coordinate.latitude, longitude: l.coordinate.longitude, accuracy: l.horizontalAccuracy, at: l.timestamp,
                    speed: l.speed >= 0 && l.speedAccuracy >= 0 ? l.speed : nil,
                    speedAccuracy: l.speed >= 0 && l.speedAccuracy >= 0 ? l.speedAccuracy : nil,
                    course: l.course >= 0 && l.courseAccuracy >= 0 && l.courseAccuracy < 45 ? l.course : nil)
        }
        Task { @MainActor in Engine.shared.walkFixes(fixes) }
    }

    /// Precise Location on for Virt. Off, iOS gives only a rough area (about 1 to 3 km), which can't measure a walk.
    var precise: Bool { testing ? !ProcessInfo.processInfo.arguments.contains("-uitest-walk-rough") : manager.accuracyAuthorization == .fullAccuracy }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let denied = permission == .denied, precise = self.precise
        Task { @MainActor in
            Engine.shared.walkPermission(denied: denied)
            Engine.shared.walkPrecise(precise)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // kCLErrorLocationUnknown is passing (it keeps trying); denied is the same as the setting turned off
        guard (error as? CLError)?.code == .denied else { return }
        Task { @MainActor in Engine.shared.walkPermission(denied: true) }
    }
}

/// The walk kept on this phone while it runs (iOS may end Virt mid-walk and launch it again for a fix): the board and
/// the route, in one file in Application Support, readable with the phone locked after its first unlock
/// (`completeUntilFirstUserAuthentication`), so it records while locked. Deleted when the walk is over; a walk or
/// run's route is written on for the page's answer first (App/Routes.swift: kept after Save walk, Tyler, Dec 18).
/// Never sent anywhere, never in UserDefaults, never logged.
enum WalkStore {
    struct File: Codable {
        var board: WalkBoard
        /// [latitude, longitude, epoch seconds, meters so far] for each fix the distance was measured from (builds up
        /// to 122 wrote three numbers, for every fix the board kept).
        var route: [[Double]]
    }

    static let maxPoints = 20_000

    static var url: URL? {
        guard let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return dir.appendingPathComponent("Walks", isDirectory: true).appendingPathComponent("current.json")
    }

    static func save(_ f: File) {
        guard let url, let data = try? JSONEncoder().encode(f) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// The kept walk, if the file holds one. A damaged or half-written file (a dead battery mid-write can't make one:
    /// writes are atomic, but just in case) is deleted, never a crash.
    static func load() -> File? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        guard let f = try? JSONDecoder().decode(File.self, from: data) else { delete(); return nil }
        return f
    }

    static func delete() {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
