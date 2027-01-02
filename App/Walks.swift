import CoreLocation
import CoreMotion
import Foundation
import VirtCore

/// A walk's sensors (Dec 2026, docs/next-native.md section 1; the rules are VirtCore's WalkBoard): Core Location for
/// distance, the pedometer for steps. Started only from the page's `walk.start` (a tap). The first time, iOS is
/// asked for location When In Use and nothing starts until it answers (VirtCore's `WalkAsk`, Dec 19, 2026: the walk
/// used to start under iOS's question, and ended on the first refusal-like signal). With the phone locked it keeps going through the `location` background mode
/// (`allowsBackgroundLocationUpdates`, the blue indicator shown) and a `CLBackgroundActivitySession`.
///
/// Every callback goes to the Engine on the main actor, the way the rest of the app hands work over
/// (`Task { @MainActor in ... }`); the board drops a fix that arrives out of order, so their order doesn't matter.
/// The fixes go only to the Engine and the walk file on this phone. Nothing here is ever logged.
///
/// The test build's `-uitest-walk` feeds made-up fixes instead (a straight walk north at 1.4 m/s), with no
/// permission asked, unless `VIRT_WALK_PERMISSION` stands in for iOS: `ask` (never asked: the answer comes
/// `VIRT_WALK_PERMISSION_AFTER` seconds after the ask, 3 unless said, and is Allow unless `VIRT_WALK_ANSWER` is
/// `deny`, or `none`: the question goes away unanswered), `deny` (off already), anything else allowed.
final class WalkTracker: NSObject, CLLocationManagerDelegate {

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
    /// The test build's stand-in for what iOS says (only with `-uitest-walk`), and its answer on its way.
    private var fakeAuth: WalkAuth = .allowed
    private var fakeAnswer: Timer?
    /// How many times iOS was asked this launch (the test build's status line).
    private(set) var asks = 0

    override init() {
        #if DEBUG
        testing = ProcessInfo.processInfo.arguments.contains("-uitest-walk")
        speed = ProcessInfo.processInfo.environment["VIRT_WALK_SPEED"].flatMap(Double.init).map { min(max($0, 0.5), 6.9) } ?? 1.4
        #else
        testing = false
        speed = 1.4
        #endif
        super.init()
        #if DEBUG
        if testing {
            switch ProcessInfo.processInfo.environment["VIRT_WALK_PERMISSION"] {
            case "ask": fakeAuth = .notDetermined
            case "deny": fakeAuth = .denied
            default: fakeAuth = .allowed
            }
        }
        #endif
        manager.delegate = self
        manager.activityType = .fitness
        manager.desiredAccuracy = kCLLocationAccuracyBest
        // every fix, unfiltered: the board's own rules decide what counts (a distance filter here would hide the
        // noise the smoother needs to see, and cut corners). Tried again for the battery on Dec 29, 2026: 1.5, 2 and 3 m
        // each broke a WalkAccuracyTests bound, for 10 to 25 percent fewer wake-ups at 2 m and the same GPS power
        manager.distanceFilter = kCLDistanceFilterNone
        // never paused by iOS: with While Using the App it doesn't start again by itself, and the rest of the walk is lost
        manager.pausesLocationUpdatesAutomatically = false
    }

    /// What iOS says right now, read from iOS every time (never kept: it may have changed in Settings).
    var auth: WalkAuth {
        if testing { return fakeAuth }
        switch manager.authorizationStatus {
        case .notDetermined: return .notDetermined
        case .authorizedWhenInUse, .authorizedAlways: return .allowed
        case .restricted: return .restricted
        default: return .denied
        }
    }

    /// Asks iOS for location While Using the App. Nothing is started here: the answer comes back through
    /// `locationManagerDidChangeAuthorization` (the Engine's `walkAuth`), and the walk starts then.
    func ask() {
        asks += 1
        if testing {
            #if DEBUG
            let env = ProcessInfo.processInfo.environment
            let after = env["VIRT_WALK_PERMISSION_AFTER"].flatMap(Double.init).map { min(max($0, 0.1), 60) } ?? 3
            let answer: WalkAuth = env["VIRT_WALK_ANSWER"] == "deny" ? .denied : .allowed
            fakeAnswer?.invalidate()
            fakeAnswer = nil
            if env["VIRT_WALK_ANSWER"] == "none" { return }
            fakeAnswer = Timer.scheduledTimer(withTimeInterval: after, repeats: false) { [weak self] _ in
                guard let self else { return }
                self.fakeAuth = answer
                let precise = self.precise
                Task { @MainActor in Engine.shared.walkAuth(answer, precise: precise) }
            }
            #endif
            return
        }
        manager.requestWhenInUseAuthorization()
    }

    /// Starts measuring, for a walk that may run (location allowed; a walk found going at launch starts here too and
    /// waits for iOS if it must). It never asks. Steps count from `since`, the walk's start, so a relaunch mid-walk
    /// catches up. The pedometer may bring up iOS's Motion question the first time: the walk runs on either way
    /// (refused, there are just no steps), and its time is the clock's, so the question changes nothing.
    func start(since: Date) {
        stop()
        if testing {
            // from the walk's own start, so a relaunch mid-walk carries on from where it was
            fixtureStart = since
            fixture = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.fixtureTick() }
            return
        }
        manager.desiredAccuracy = kCLLocationAccuracyBest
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

    /// Paused: nothing is measured, so GPS is turned down (a rough place from cell and Wi-Fi). Updates never stop: that
    /// keeps Virt running while locked, so the lock screen's Resume can bring GPS straight back.
    func rest(_ paused: Bool) {
        guard !testing else { return }
        let want = paused ? kCLLocationAccuracyHundredMeters : kCLLocationAccuracyBest
        if manager.desiredAccuracy != want { manager.desiredAccuracy = want }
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
        // VIRT_WALK_AT ("lat,lon") starts it somewhere else, for pictures with no real place in them
        let at = (ProcessInfo.processInfo.environment["VIRT_WALK_AT"] ?? "").split(separator: ",").compactMap { Double($0) }
        let (lat, lon) = at.count == 2 ? (at[0], at[1]) : (37.3349, -122.0090)
        let fix = WalkFix(latitude: lat + speed * t / 111_195.08, longitude: lon, accuracy: rough ? 1_500 : 5, at: Date(),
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

    /// Location came on for a walk that's measuring (allowed after a launch that found it not yet answered): Core
    /// Location is told to deliver again. Harmless when it already is.
    func resume() {
        guard !testing, session != nil else { return }
        manager.startUpdatingLocation()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let auth = self.auth, precise = self.precise
        Task { @MainActor in Engine.shared.walkAuth(auth, precise: precise) }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // kCLErrorLocationUnknown is passing (it keeps trying). A "denied" error ends the walk only when iOS itself
        // says location is off for Virt right now: Core Location also reports it in passing while still allowed
        // (under iOS's own question, or as the setting settles), and that is a gap in GPS, nothing more.
        guard (error as? CLError)?.code == .denied else { return }
        let auth = self.auth, precise = self.precise
        guard WalkAsk.endsWalk(auth: auth) else { return }
        Task { @MainActor in Engine.shared.walkAuth(auth, precise: precise) }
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
        /// Who it's with, live (Jan 1, 2027; VirtCore's WalkTogether). Added, optional: the build before reads the rest.
        var together: WalkTogether?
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
