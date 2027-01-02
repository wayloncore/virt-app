import Foundation

// Walks (Dec 2026, docs/next-native.md section 1; the bridge contract is docs/walk-bridge.md): GPS distance, moving
// time, pace and steps, with the phone locked. These are the rules, plain values tested on Linux; the app's side is
// App/Walks.swift and Engine. The fixes stay on the phone (only a finished walk's line can be sent, to a friend: RouteShare.swift): not on the bridge, not in `today`, not in
// the Live Activity, never in a log. Only numbers go to the page: meters, seconds, steps.

/// One location fix, as Core Location gives it.
public struct WalkFix: Codable, Equatable, Sendable {
    public var latitude: Double
    public var longitude: Double
    /// Horizontal accuracy in meters (Core Location's `horizontalAccuracy`; negative means the fix is invalid).
    public var accuracy: Double
    public var at: Date
    /// Core Location's Doppler speed (m/s) and its accuracy, and course (degrees from north); nil when iOS gives none.
    /// Added, optional.
    public var speed: Double?
    public var speedAccuracy: Double?
    public var course: Double?

    public init(latitude: Double, longitude: Double, accuracy: Double, at: Date, speed: Double? = nil,
                speedAccuracy: Double? = nil, course: Double? = nil) {
        self.latitude = latitude; self.longitude = longitude; self.accuracy = accuracy; self.at = at
        self.speed = speed.flatMap { $0.isFinite && $0 >= 0 && $0 < 100 ? $0 : nil }
        self.speedAccuracy = speedAccuracy.flatMap { $0.isFinite && $0 > 0 && $0 < 100 ? $0 : nil }
        self.course = course.flatMap { $0.isFinite && $0 >= 0 && $0 < 360 ? $0 : nil }
    }

    /// A real place on Earth with a usable accuracy number and a usable time.
    var plausible: Bool {
        latitude.isFinite && longitude.isFinite && abs(latitude) <= 90 && abs(longitude) <= 180
            && accuracy.isFinite && accuracy >= 0 && Limits.sane(at)
    }
}

public enum WalkState: String, Codable, Sendable {
    case running, paused, stopped
}

/// Distance on the Earth's surface (Haversine, mean radius), in meters.
public enum Haversine {
    public static let earthRadius: Double = 6_371_008.8

    public static func meters(_ a: WalkFix, _ b: WalkFix) -> Double {
        let rad = Double.pi / 180
        let dLat = (b.latitude - a.latitude) * rad
        let dLon = (b.longitude - a.longitude) * rad
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(a.latitude * rad) * cos(b.latitude * rad) * sin(dLon / 2) * sin(dLon / 2)
        let c = 2 * atan2(sqrt(min(1, max(0, h))), sqrt(max(0, 1 - h)))
        return earthRadius * c
    }
}

/// One walk, from `walk.start` to `walk.stop`.
///
/// - Fixes are filtered: an accuracy worse than `maxAccuracy`, a place that isn't one, a time out of order or ahead of
///   the clock, and a jump faster than `maxSpeed` from the last kept fix are dropped. A move smaller than the fix's own
///   noise isn't counted yet (standing still never adds distance), but it isn't lost either: the anchor stays put
///   until the distance from it is real.
/// - After a gap (a tunnel), the next fix counts the straight line from the last kept one if that's a walkable
///   speed; otherwise it starts again from there with no distance. `stuckLimit` jumps in a row also start again from
///   the newest fix, so one bad kept fix can't freeze the walk.
/// - Moving time leaves pauses out. Pace is over the last `paceWindow` meters (nil before that much).
/// - `quietLimit` with no fix and no button ends it (the app stops it; the page hears `stopped`, reason `quiet`).
/// - Kept on the phone (the app's walk file, with the same file protection as the route) and read back with
///   `restored` after iOS relaunches the app mid-walk.
///
/// - Walk or run (Tyler, Dec 18, 2026; docs/walk-bridge.md, "Walk or run"): a page that sends `unit` on
///   `walk.start` gets splits. Each time the distance passes a full mile or kilometer, the moving time at that point is
///   kept (`marks`, worked out between the two fixes on either side), so the splits, the leftover part and the fastest
///   full unit come from the same meters the page sees (WalkSplits.swift).
///
/// Saved-data rule: fields are only ever added, each new one optional.
public struct WalkBoard: Codable, Equatable, Sendable {
    public static let maxAccuracy: Double = 30
    public static let maxSpeed: Double = 7
    public static let paceWindow: Double = 200
    public static let quietLimit: TimeInterval = 30 * 60
    /// While paused, GPS is turned down (App/Walks.swift) and may say nothing for long, so quiet takes longer.
    public static let pausedQuietLimit: TimeInterval = 2 * 60 * 60
    /// A fix more than this far ahead of the phone's clock is refused.
    public static let clockSlack: TimeInterval = 5
    /// After a gap this long, a jump that's too fast starts again from the new fix instead of being dropped.
    public static let gapRestart: TimeInterval = 120
    public static let stuckLimit = 5
    /// Caps, so nothing on the board can grow without bound: about a long day's walk.
    public static let maxMeters: Double = 200_000
    public static let maxLength: TimeInterval = 12 * 60 * 60
    public static let maxSteps = 300_000
    /// A pace outside this (seconds per km) is noise, not a walk.
    public static let paceRange: ClosedRange<Int> = 120...3_600
    /// The most full units kept (200 km is 200 kilometers or 125 miles).
    public static let maxMarks = 250
    /// Under this Doppler speed (m/s), a reading says still.
    public static let stillSpeed: Double = 0.35
    /// With no speed from iOS, steps this recent (s) say moving (the pedometer speaks about every 2.5 s while walking).
    public static let stepWindow: TimeInterval = 5
    /// With no speed, how long after the last steps a stop keeps its place for a late pedometer update (s).
    public static let lateSteps: TimeInterval = 15


    public struct PaceSample: Codable, Equatable, Sendable {
        public var meters: Double
        public var moving: TimeInterval
    }

    public private(set) var id: String
    public private(set) var title: String
    public private(set) var state: WalkState
    public private(set) var startedAt: Date
    public private(set) var pausedAt: Date?
    public private(set) var pausedTotal: TimeInterval
    public private(set) var endedAt: Date?
    public private(set) var meters: Double
    public private(set) var steps: Int?
    /// The last kept fix: distance is measured from here. On the phone only.
    public private(set) var anchor: WalkFix?
    /// The last fix heard at all, kept or not, and its accuracy (for `accuracy(now:)`).
    public private(set) var lastFixAt: Date?
    public private(set) var lastAccuracy: Double?
    /// The last sign of the walk: a fix, a button, a page message.
    public private(set) var lastSignAt: Date
    public private(set) var pace: [PaceSample]
    /// Jumps dropped in a row.
    public private(set) var jumps: Int
    /// Why it ended, when it ended on its own ("quiet", "denied").
    public private(set) var endReason: String?
    /// Walk or run (Dec 18, 2026), all added and optional: the page's unit (a page that sends it gets splits, the
    /// native map and `finished`), the moving time at each full unit, and what the live screen shows from the page.
    public private(set) var unit: WalkUnit?
    public private(set) var marks: [Double]?
    public private(set) var weekLine: String?
    public private(set) var weekFraction: Double?
    public private(set) var part: WalkPart?
    /// The last fix taken as it came (Dec 18): a jump is judged against it, never against the smoothed line, which
    /// trails a fast walker; it's also where the map's dot sits. On the phone only. Added, optional.
    public private(set) var lastRaw: WalkFix?
    /// The smoother's state (WalkFilter), Doppler readings under 0.35 m/s in a row, and the pedometer's recent counts.
    /// On the phone only. Added, optional.
    public private(set) var filter: WalkFilter?
    public private(set) var lows: Int?
    public private(set) var stepLog: [StepMark]?

    public init(id: String, title: String, now: Date, options: WalkStartOptions = WalkStartOptions()) {
        self.id = id
        self.title = Limits.cut(title.isEmpty ? "Walk" : title)
        state = .running
        startedAt = now
        pausedTotal = 0
        meters = 0
        lastSignAt = now
        pace = []
        jumps = 0
        unit = options.unit
        marks = options.unit == nil ? nil : []
        weekLine = options.weekLine
        weekFraction = options.weekFraction
        part = options.part
    }

    /// A walk or run started by a page that knows the walk-or-run contract (it sent `unit`): splits, the native map,
    /// `finished` and the kept route. An older page's walk is exactly as before.
    public var walkOrRun: Bool { unit != nil }

    // MARK: - Fixes

    /// Takes one fix. Returns true when it was kept (distance may or may not have grown).
    @discardableResult
    public mutating func add(_ fix: WalkFix, now: Date) -> Bool {
        guard state != .stopped, fix.plausible else { return false }
        // too far ahead of the clock, or from before the walk: not this walk's
        guard fix.at.timeIntervalSince(now) <= Self.clockSlack, fix.at.timeIntervalSince(startedAt) >= -Self.clockSlack else { return false }
        if let last = lastFixAt, fix.at <= last { return false }  // out of order, or the same one twice
        lastFixAt = fix.at
        // paused, GPS is turned down on purpose: a rough fix then says nothing about the signal
        if state == .running { lastAccuracy = fix.accuracy }
        lastSignAt = max(lastSignAt, min(now, fix.at))
        // rule 1: a fix vaguer than 30 m is dropped
        guard state == .running, fix.accuracy <= Self.maxAccuracy else { return false }
        guard anchor != nil, var k = filter, let r = lastRaw else {
            restart(at: fix)
            sample(at: fix.at)
            return true
        }
        let dt = fix.at.timeIntervalSince(r.at)
        guard dt > 0 else { return false }
        let d = Haversine.meters(r, fix)
        guard d.isFinite else { return false }
        // rule 2: a jump faster than anyone walks or runs, beyond what the two fixes' own noise explains, is dropped;
        // after a long gap, or several in a row, measuring starts again from the new fix, counting nothing
        if d - min(fix.accuracy + r.accuracy, 40) > Self.maxSpeed * dt {
            jumps += 1
            if dt >= Self.gapRestart || jumps >= Self.stuckLimit {
                jumps = 0
                restart(at: fix)
                return true
            }
            return false
        }
        jumps = 0
        lastRaw = fix
        // rule 3: one smoother (WalkFilter), trusting each fix by its accuracy and iOS's Doppler speed and course
        k.update(fix)
        filter = k
        let here = k.position
        // rule 4: moving or not. With iOS's speed, the speed alone decides: stopped once it reads under 0.35 m/s three
        // times in a row. With no speed (often indoors), moving only with steps in the last 5 s. Stopped, nothing counts
        if let v = fix.speed {
            lows = v < Self.stillSpeed ? (lows ?? 0) + 1 : 0
        } else {
            lows = recentSteps(at: fix.at) ? 0 : 3
        }
        if (lows ?? 0) >= 3 {
            k.stop()
            filter = k
            // with no speed, a pedometer update can come late: while the last step is 15 s old or less, the anchor
            // stays, so the way walked meanwhile is counted once the steps land
            let late = fix.speed == nil && (lastStepAt(before: fix.at).map { fix.at.timeIntervalSince($0) <= Self.lateSteps } ?? false)
            if !late { anchor = here }
            return true
        }
        // rule 5: the path moves on only once the smoothed position is past its own noise (twice its spread), so
        // jitter never adds up; the path walked is what counts, never start to end
        guard let a = anchor else { return true }
        let dm = Haversine.meters(a, here)
        guard dm.isFinite, dm >= max(2, 2 * k.spread) else { return true }
        count(dm, from: a, to: here)
        sample(at: fix.at)
        return true
    }

    /// Starts measuring again from this fix (the first fix, a resume, a long gap), counting nothing.
    private mutating func restart(at fix: WalkFix) {
        filter = WalkFilter(fix)
        anchor = WalkFix(latitude: fix.latitude, longitude: fix.longitude, accuracy: fix.accuracy, at: fix.at)
        lastRaw = fix
        lows = 0
    }

    /// When the pedometer last counted new steps, at or before `now`.
    func lastStepAt(before now: Date) -> Date? {
        guard let log = stepLog else { return nil }
        for (i, m) in log.enumerated().reversed() where m.at <= now.addingTimeInterval(Self.clockSlack) {
            guard i > 0 || log.count < 30 else { return nil }
            if m.count > (i > 0 ? log[i - 1].count : 0) { return m.at }
        }
        return nil
    }

    /// Steps counted in the `stepWindow` before `now` (the pedometer only speaks when there are new steps, so silence is
    /// standing still, or no pedometer).
    func recentSteps(at now: Date) -> Bool {
        guard let log = stepLog else { return false }
        for (i, m) in log.enumerated().reversed() {
            let age = now.timeIntervalSince(m.at)
            if age > Self.stepWindow { return false }
            if age < -Self.clockSlack { continue }
            // the oldest kept mark has no mark before it once the log is full: it says nothing
            guard i > 0 || log.count < 30 else { return false }
            if m.count > (i > 0 ? log[i - 1].count : 0) { return true }
        }
        return false
    }

    /// Adds a move to the distance, with each full unit it passes, and moves the anchor there.
    private mutating func count(_ dm: Double, from a: WalkFix, to b: WalkFix) {
        let before = meters
        meters = min(Self.maxMeters, meters + dm)
        // each full mile or kilometer passed between the two, at its moving time
        markUnits(from: before, to: meters, t0: moving(at: a.at), t1: moving(at: b.at))
        anchor = b
    }

    /// At a pause or the finish: the last bit of the path, from the anchor to where the smoothed line is, counts (2 m
    /// or more), then measuring starts again.
    private mutating func flush() {
        if let a = anchor, let k = filter, (lows ?? 0) < 3 {
            let here = k.position
            let dm = Haversine.meters(a, here)
            if dm.isFinite, dm >= 2 { count(dm, from: a, to: here) }
        }
        anchor = nil
        lastRaw = nil
        filter = nil
        lows = 0
    }

    /// The moving time at each full unit between `m0` and `m1` meters, in a straight line between the two fixes.
    private mutating func markUnits(from m0: Double, to m1: Double, t0: TimeInterval, t1: TimeInterval) {
        guard let u = unit?.meters, m1 > m0, t0.isFinite, t1.isFinite else { return }
        var list = marks ?? []
        while list.count < Self.maxMarks {
            let b = Double(list.count + 1) * u
            guard b <= m1 else { break }
            let f = max(0, min(1, (b - m0) / (m1 - m0)))
            list.append(max(list.last ?? 0, t0 + f * (t1 - t0)))
        }
        marks = list
    }

    private mutating func sample(at: Date) {
        pace.append(PaceSample(meters: meters, moving: moving(at: at)))
        // keep the newest sample at least a window back, and nothing older
        if let k = pace.lastIndex(where: { meters - $0.meters >= Self.paceWindow }), k > 0 {
            pace.removeFirst(k)
        }
        if pace.count > 2_000 { pace.removeFirst(pace.count - 2_000) }
    }

    /// Steps from the pedometer since the walk started (only ever up, and capped).
    public mutating func setSteps(_ n: Int, at: Date? = nil) {
        guard n >= 0, n <= Self.maxSteps, n >= (steps ?? 0) else { return }
        steps = n
        guard let at, Limits.sane(at) else { return }
        var log = stepLog ?? []
        if let l = log.last, at <= l.at { return }
        log.append(StepMark(at: at, count: n))
        if log.count > 30 { log.removeFirst(log.count - 30) }
        stepLog = log
    }

    // MARK: - Buttons

    public mutating func pause(now: Date) {
        guard state == .running else { return }
        flush()  // no distance across a pause: the first fix after it starts again
        state = .paused
        pausedAt = max(now, startedAt)
        lastSignAt = now
    }

    public mutating func resume(now: Date) {
        guard state == .paused else { return }
        if let p = pausedAt { pausedTotal = min(Self.maxLength, pausedTotal + max(0, now.timeIntervalSince(p))) }
        pausedAt = nil
        state = .running
        lastSignAt = now
    }

    public mutating func stop(now: Date, reason: String? = nil) {
        guard state != .stopped else { return }
        if state == .running { flush() }
        if let p = pausedAt { pausedTotal = min(Self.maxLength, pausedTotal + max(0, now.timeIntervalSince(p))) }
        pausedAt = nil
        endedAt = max(now, startedAt)
        state = .stopped
        endReason = reason
        anchor = nil
        lastRaw = nil
    }

    /// A page message about this walk is a sign of it too.
    public mutating func heard(now: Date) { lastSignAt = max(lastSignAt, now) }

    // MARK: - What it says

    /// Moving time at `at` (pauses left out), between 0 and `maxLength`. A clock set back reads 0, never less.
    public func moving(at: Date) -> TimeInterval {
        let end = endedAt ?? pausedAt ?? at
        let t = end.timeIntervalSince(startedAt) - pausedTotal
        guard t.isFinite else { return 0 }
        return min(Self.maxLength, max(0, t))
    }

    /// Seconds per kilometer over the last `paceWindow` meters; nil before that, or when it isn't a walk's pace.
    public var paceSecPerKm: Int? {
        guard let now = pace.last, let from = pace.last(where: { now.meters - $0.meters >= Self.paceWindow }) else { return nil }
        let dm = now.meters - from.meters, dt = now.moving - from.moving
        guard dm > 0, dt > 0 else { return nil }
        let p = (dt / dm * 1000).rounded()
        guard p.isFinite, p >= Double(Self.paceRange.lowerBound), p <= Double(Self.paceRange.upperBound) else { return nil }
        return Int(p)
    }

    /// "good" (a fix within 15 s, 20 m or better), "weak" (one within a minute), "none". Paused, GPS is
    /// turned down and fixes may not come, so the last one's accuracy stands.
    public func accuracy(now: Date) -> String {
        guard let at = lastFixAt, let acc = lastAccuracy else { return "none" }
        let age = now.timeIntervalSince(at)
        if state == .paused { return acc <= 20 ? "good" : "weak" }
        guard age <= 60 else { return "none" }
        return age <= 15 && acc <= 20 ? "good" : "weak"
    }

    /// No fix and no button for `quietLimit` (`pausedQuietLimit` while paused): the app ends it.
    public func isQuiet(now: Date) -> Bool {
        guard state != .stopped else { return false }
        let since = now.timeIntervalSince(lastSignAt)
        return since >= (state == .paused ? Self.pausedQuietLimit : Self.quietLimit)
    }

    public var active: Bool { state != .stopped }

    /// How long a finished walk waits on the phone for the page's answer (Save or Discard): as long as its route does
    /// (`RoutePlan.answerWindow`, 24 hours; it was 30 minutes, and never past a relaunch, before Dec 31, 2026).
    public static let answerWindow = RoutePlan.answerWindow

    /// `endReason` when Location was turned off for Virt mid-walk.
    public static let locationOff = "denied"

    /// Finished, with no answer from the page yet, and still in time for one. A clock set back up to a day keeps it, as
    /// it keeps the route.
    public func waitsForAnswer(now: Date) -> Bool {
        guard state == .stopped, let e = endedAt else { return false }
        return abs(now.timeIntervalSince(e)) <= Self.answerWindow
    }

    /// Whether the page's `walk.stop` is its answer, after which Virt keeps nothing of the numbers (true), or only its
    /// Finish, after which the walk waits for Save or Discard as it does however else it ends (false). An answer: a
    /// stop for a walk that's already over, a discard (`keep: false`), or any stop from a page without the map, which
    /// has no other answer to give (docs/walk-bridge.md: Virt keeps nothing after it).
    public func stopIsTheAnswer(keep: Bool) -> Bool { !active || !keep || !walkOrRun }

    /// Whether the Lock Screen may show this walk: while it goes, and for 30 minutes once finished there or by the quiet
    /// rule (as before), however long it then waits for its answer. A timer on the board comes before a finished walk
    /// (`WalkRule.display`).
    public func onLockScreen(now: Date) -> Bool {
        guard state == .stopped else { return true }
        guard let e = endedAt else { return false }
        return abs(now.timeIntervalSince(e)) <= Self.quietLimit
    }

    /// What the Live Activity shows. Readable by the build before (it knows no `walk` field): a stopwatch labeled
    /// "Walk" counting the moving time.
    public func display(now: Date) -> TimerDisplay {
        let t = moving(at: now)
        var d = TimerDisplay(id: "walk:\(id)", kind: .other, label: "Walk", next: "", paused: state == .paused)
        if state == .running {
            d.countsUpFrom = now.addingTimeInterval(-t)
        } else {
            d.countsUpFrom = startedAt.addingTimeInterval(pausedTotal)
            d.elapsed = t
        }
        d.walk = WalkInfo(meters: meters.rounded(), paceSecPerKm: paceSecPerKm, steps: steps, paused: state != .running)
        return d
    }

    /// What the page hears (`kinetic:walk`). A walk or run (`unit` sent) adds its splits, and once it's over says
    /// `finished` with the final numbers; an older page's walk hears exactly what it always has.
    public func event(now: Date) -> WalkEvent {
        var e = WalkEvent(id: id, state: state.rawValue, startedAt: (startedAt.timeIntervalSince1970 * 1000).rounded(),
                          movingSeconds: Int(moving(at: now).rounded()), meters: Int(min(Self.maxMeters, max(0, meters)).rounded()),
                          paceSecPerKm: paceSecPerKm, steps: steps, accuracy: accuracy(now: now), reason: endReason)
        // location was turned off mid-walk: `denied` with what was measured, each time the page hears it
        if state == .stopped, endReason == Self.locationOff {
            e.state = "denied"
            e.reason = "location"
            e.accuracy = "none"
        }
        guard let u = unit else { return e }
        e.unit = u.rawValue
        e.seconds = e.movingSeconds
        e.paceSecPerUnit = averagePace(now: now)
        e.splits = splits
        if state == .stopped {
            if endReason != Self.locationOff { e.state = "finished" }
            e.endedAt = endedAt.map { ($0.timeIntervalSince1970 * 1000).rounded() }
            e.last = last(now: now)
            e.fastest = fastest
        }
        return e
    }

    // MARK: - Kept on the phone

    /// The walk as it was kept, if it can still be one at `now`: every time and number usable, and started no longer
    /// than `maxLength` ago, or finished and still waiting for the page's answer (`waitsForAnswer`). Otherwise nil (the
    /// app deletes the file). A build before this one drops a finished walk here, as it always has.
    public static func restored(_ w: WalkBoard?, now: Date) -> WalkBoard? {
        guard let w, w.sane else { return nil }
        if w.state == .stopped { return w.waitsForAnswer(now: now) ? w : nil }
        let age = now.timeIntervalSince(w.startedAt)
        guard age >= -Self.clockSlack, age <= Self.maxLength else { return nil }
        return w
    }

    var sane: Bool {
        guard Limits.checkedID(id) != nil, Limits.sane(startedAt), Limits.sane(pausedAt), Limits.sane(endedAt),
              Limits.sane(lastFixAt), Limits.sane(lastSignAt) else { return false }
        guard meters.isFinite, meters >= 0, meters <= Self.maxMeters,
              pausedTotal.isFinite, pausedTotal >= 0, pausedTotal <= Self.maxLength else { return false }
        if let s = steps, s < 0 || s > Self.maxSteps { return false }
        if let a = lastAccuracy, !a.isFinite { return false }
        if let a = anchor, !a.plausible { return false }
        if let k = filter, !k.sane { return false }
        if let m = lastRaw, !m.plausible { return false }
        guard pace.count <= 2_000 else { return false }
        if let m = marks {
            guard m.count <= Self.maxMarks, m.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= Self.maxLength }),
                  zip(m, m.dropFirst()).allSatisfy({ $0 <= $1 }) else { return false }
        }
        if let f = weekFraction, !(f.isFinite && f >= 0 && f <= 1) { return false }
        if let p = part, !p.sane { return false }
        return pace.allSatisfy { $0.meters.isFinite && $0.moving.isFinite && $0.meters >= 0 && $0.meters <= Self.maxMeters }
    }

    public func encoded() -> Data? { try? JSONEncoder().encode(self) }
    public static func decode(_ data: Data?) -> WalkBoard? { data.flatMap { try? JSONDecoder().decode(WalkBoard.self, from: $0) } }
}

/// The Live Activity's walk (an added, optional field on `TimerDisplay`; the build before ignores it).
public struct WalkInfo: Codable, Hashable, Sendable {
    public var meters: Double
    public var paceSecPerKm: Int?
    public var steps: Int?
    public var paused: Bool

    public init(meters: Double, paceSecPerKm: Int? = nil, steps: Int? = nil, paused: Bool = false) {
        self.meters = meters; self.paceSecPerKm = paceSecPerKm; self.steps = steps; self.paused = paused
    }
}

/// The `kinetic:walk` event's detail (docs/walk-bridge.md). Numbers only: meters, seconds, steps; never a place.
public struct WalkEvent: Codable, Equatable, Sendable {
    public var id: String
    /// "running", "paused", "stopped", "denied" (location is off for Virt), "busy" (a workout is live).
    public var state: String
    /// Epoch milliseconds.
    public var startedAt: Double
    public var movingSeconds: Int
    public var meters: Int
    public var paceSecPerKm: Int?
    public var steps: Int?
    /// "good", "weak", "none".
    public var accuracy: String
    /// Why it stopped on its own ("quiet", "denied"), or why it didn't start ("workout": a countdown is running).
    public var reason: String?
    /// Walk or run (Dec 18, 2026), added and optional: only for a walk whose page sent `unit`, so an older page hears
    /// exactly what it always has. Numbers only, never a place.
    /// "mi" or "km", as the page asked.
    public var unit: String?
    /// The same number as `movingSeconds` (the contract's name for it).
    public var seconds: Int?
    /// The average pace, in seconds per unit; left out before 200 m or outside a walking or running pace.
    public var paceSecPerUnit: Int?
    /// Each full unit and its moving time, in order.
    public var splits: [WalkSplit]?
    /// Once it's over (`finished`): when it ended (epoch ms), the leftover part, the fastest full unit (with two or
    /// more), and whether Virt kept a route it can draw for the picture.
    public var endedAt: Double?
    public var last: WalkLast?
    public var fastest: Int?
    public var route: Bool?
    /// Added Dec 18, optional: false while Precise Location is off for Virt (iOS gives only a rough area, so distance
    /// can't be measured; the time still runs). Left out otherwise.
    public var precise: Bool?
    /// Added Jan 1, 2027, optional: the friend this walk is with (WalkTogether.swift), only when the page said there is one.
    public var friend: WalkFriend?

    public static func refused(id: String, state: String, reason: String, now: Date) -> WalkEvent {
        WalkEvent(id: id, state: state, startedAt: (now.timeIntervalSince1970 * 1000).rounded(), movingSeconds: 0, meters: 0,
                  paceSecPerKm: nil, steps: nil, accuracy: "none", reason: reason)
    }

    /// The event as the page gets it: `window.dispatchEvent(new CustomEvent('kinetic:walk', { detail }))`.
    public var script: String {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        let json = (try? e.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return "window.dispatchEvent(new CustomEvent('kinetic:walk', { detail: \(json) }));"
    }
}

/// What the page asks (docs/walk-bridge.md): start, pause, resume, stop; and for walk or run (Dec 18, 2026): keep
/// or discard the finished route, delete a kept one, show its map, and bring the live map back.
public enum WalkMessage: Equatable, Sendable {
    /// `options`: what a walk-or-run page adds (unit, the week's line, a part of a workout). Left out: an older page.
    case start(id: String, title: String?, options: WalkStartOptions = WalkStartOptions())
    case pause(id: String)
    case resume(id: String)
    /// `keep: false` discards. Left out, it's kept (a walk is never lost by a missing field).
    case stop(id: String, keep: Bool)
    /// The person tapped Save walk: the finished route is kept on this phone.
    case keep(id: String)
    /// The person tapped Discard: the finished route goes.
    case discard(id: String)
    /// The person deleted the walk in History: its kept route goes.
    case delete(id: String)
    /// The kept route on a full-screen map, read-only.
    case map(id: String)
    /// The live map again, after the chevron minimized it.
    case show

    /// True for a `walk.*` message, valid or not (so it never goes to the timer's Engine path).
    public static func isWalk(object: Any) -> Bool {
        guard let d = object as? [String: Any], let t = d["type"] as? String else { return false }
        return t.hasPrefix("walk.")
    }

    public static func decode(object: Any) -> WalkMessage? {
        guard let d = object as? [String: Any], let t = d["type"] as? String else { return nil }
        switch t {
        case "walk.show":
            return .show
        case "walk.keep", "walk.discard", "walk.delete", "walk.map":
            // a route's id names its file: 8 to 40 of A-Za-z0-9_- (Limits.routeID), nothing else
            guard let id = Limits.routeID(d["id"] as? String) else { return nil }
            switch t {
            case "walk.keep": return .keep(id: id)
            case "walk.discard": return .discard(id: id)
            case "walk.delete": return .delete(id: id)
            default: return .map(id: id)
            }
        default:
            break
        }
        guard let id = Limits.checkedID(d["id"] as? String) else { return nil }
        switch t {
        case "walk.start":
            let title = (d["title"] as? String).map(Limits.cut)
            // a number out of range in what the page added makes the whole message invalid (Limits)
            guard let options = WalkStartOptions.read(d) else { return nil }
            return .start(id: id, title: title, options: options)
        case "walk.pause": return .pause(id: id)
        case "walk.resume": return .resume(id: id)
        case "walk.stop": return .stop(id: id, keep: (d["keep"] as? Bool) ?? true)
        default: return nil
        }
    }
}

/// The lock screen's and Dynamic Island's walk buttons, as the page knows them (`kinetic:command`).
public enum WalkCommand: String, CaseIterable, Codable, Sendable {
    case pause = "walk.pause"
    case resume = "walk.resume"
    case stop = "walk.stop"
}

/// A walk and a workout timer never run at once (Dec 2026), and since walk or run (Dec 18, 2026) a walk may be a
/// part of a workout: it may start while a workout is open on the page, but never while a countdown is running (the
/// page hears `busy`, reason "workout"). While a walk is going the page's workout and timer starts (and Siri's rests)
/// are ignored, so there's still only ever one clock, one Live Activity and one screen-awake rule.
public enum WalkRule {
    /// Never over a countdown, running or paused (a paused rest would come back as a second clock).
    public static func canStartWalk(board: TimerBoard, now: Date) -> Bool {
        !board.countdownRunning(now: now) && board.countdown?.paused != true
    }

    /// The page's messages during a walk: no workout start, timer start or resume (endings and the rest still count).
    public static func acceptsTimer(_ m: BridgeMessage, walk: WalkBoard?) -> Bool {
        guard let w = walk, w.active else { return true }
        switch m {
        case .workoutStart, .timerStart, .timerResume: return false
        default: return true
        }
    }

    /// A timer button (the Live Activity's, Control Center's Log set, the test build's) or a rest from Siri during a
    /// walk: none. The walk's own Pause, Resume and Finish are `WalkCommand`s, not these.
    public static func acceptsTimerCommand(walk: WalkBoard?) -> Bool { !(walk?.active ?? false) }

    /// What the Live Activity shows of the two: a walk that's going; otherwise the timer; otherwise a walk that just
    /// finished, for its half hour, only when it ended with Virt away (`endedAway`: the Lock Screen's Finish or the quiet
    /// rule, this launch). A finished walk waiting for its answer never hides a workout's timer, and one finished on the
    /// screen leaves the Lock Screen at once.
    public static func display(walk: WalkBoard?, endedAway: Bool, timer: TimerDisplay?, now: Date) -> TimerDisplay? {
        guard let w = walk, w.active || (endedAway && w.onLockScreen(now: now)) else { return timer }
        return w.active ? w.display(now: now) : timer ?? w.display(now: now)
    }
}

/// How the Live Activity writes a walk's numbers (the page formats its own). Miles where the phone uses them.
public enum WalkFormat {
    public static let metersPerMile: Double = 1_609.344

    /// "1.24 km", "0.77 mi", "320 m" (under a kilometer, metric only).
    public static func distance(_ meters: Double, miles: Bool) -> String {
        let m = meters.isFinite ? max(0, meters) : 0
        if miles { return String(format: "%.2f mi", m / metersPerMile) }
        if m < 1_000 { return "\(Int(m.rounded())) m" }
        return String(format: "%.2f km", m / 1_000)
    }

    /// "12:30 /km" or "20:07 /mi"; "--" with no pace yet.
    public static func pace(_ secPerKm: Int?, miles: Bool) -> String {
        guard let p = secPerKm, p > 0 else { return miles ? "-- /mi" : "-- /km" }
        let s = miles ? Int((Double(p) * metersPerMile / 1_000).rounded()) : p
        return "\(s / 60):" + String(format: "%02d", s % 60) + (miles ? " /mi" : " /km")
    }
}
