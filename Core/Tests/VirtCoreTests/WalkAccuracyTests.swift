import XCTest
@testable import VirtCore

/// Laps count right (Tyler, Dec 18, 1:10 PM: "accuracy and trust come first"): distance is the path walked, never start
/// to end, so circling a 400 m track adds up, an out-and-back counts both ways, standing still under GPS noise adds
/// next to nothing, and the quiet rule never ends a walk that's still moving in a small yard. Made-up fixes with
/// made-up noise: a real walk on a real track is still the proof that counts.
final class WalkAccuracyTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_795_021_200)
    let lat0 = 37.3349, lon0 = -122.0090

    /// GPS-like noise, the same every run: a drift that wanders (each axis keeps 90% of its last error, plus a step of
    /// up to `drift` m) and a jitter of up to `jitter` m on top.
    struct Noise {
        var seed = 12_345, x = 0.0, y = 0.0
        let drift: Double, jitter: Double

        init(drift: Double, jitter: Double) { self.drift = drift; self.jitter = jitter }

        mutating func r() -> Double {
            seed = (seed * 1_103_515_245 + 12_345) % 2_147_483_648
            return Double(seed) / 2_147_483_648 * 2 - 1
        }

        mutating func next() -> (north: Double, east: Double) {
            x = 0.9 * x + r() * drift
            y = 0.9 * y + r() * drift
            let n = x + r() * jitter
            let e = y + r() * jitter
            return (n, e)
        }
    }

    func fix(north: Double, east: Double, at n: Double, accuracy: Double) -> WalkFix {
        WalkFix(latitude: lat0 + north / 111_195.08, longitude: lon0 + east / (111_195.08 * cos(lat0 * .pi / 180)),
                accuracy: accuracy, at: t0.addingTimeInterval(n))
    }

    /// A 400 m track: two 84.39 m straights and two bends. (north, east) in meters at `d` meters along it.
    func track(_ d: Double) -> (Double, Double) {
        let straight = 84.39, radius = (400 - 2 * straight) / (2 * .pi)
        var d = d.truncatingRemainder(dividingBy: 400)
        if d < straight { return (d, 0) }
        d -= straight
        if d < .pi * radius { let a = d / radius; return (straight + radius * sin(a), radius - radius * cos(a)) }
        d -= .pi * radius
        if d < straight { return (straight - d, 2 * radius) }
        d -= straight
        let a = d / radius
        return (-radius * sin(a), radius + radius * cos(a))
    }

    func laps(speed: Double, count: Double) -> Double {
        var w = WalkBoard(id: "walk_laps01", title: "Walk", now: t0, options: WalkStartOptions(unit: .km))
        var noise = Noise(drift: 0.8, jitter: 1.5)
        let seconds = Int(400 * count / speed)
        for i in 0...seconds {
            let (n, e) = track(speed * Double(i))
            let z = noise.next()
            w.add(fix(north: n + z.north, east: e + z.east, at: Double(i), accuracy: 8), now: t0.addingTimeInterval(Double(i)))
        }
        return w.meters
    }

    func testLapsOnATrackAddUp() {
        let walked = laps(speed: 1.4, count: 4)
        XCTAssertEqual(walked, 1_600, accuracy: 1_600 * 0.02, "4 laps walked: \(walked) m")
        let ran = laps(speed: 3.5, count: 10)
        XCTAssertEqual(ran, 4_000, accuracy: 4_000 * 0.02, "10 laps run: \(ran) m")
    }

    func testAnOutAndBackCountsBothWays() {
        var w = WalkBoard(id: "walk_back01", title: "Walk", now: t0, options: WalkStartOptions(unit: .mi))
        var noise = Noise(drift: 0.8, jitter: 1.5)
        for i in 0...1_430 {
            let along = i < 715 ? 1.4 * Double(i) : 1.4 * Double(1_430 - i)
            let z = noise.next()
            w.add(fix(north: along + z.north, east: z.east, at: Double(i), accuracy: 8), now: t0.addingTimeInterval(Double(i)))
        }
        XCTAssertEqual(w.meters, 2_002, accuracy: 2_002 * 0.02, "1 km out, 1 km back, not 0: \(w.meters) m")
    }

    /// Five minutes standing still: under 20 m, at ordinary noise and at a vague, wandering fix.
    func testStandingStillAddsNextToNothing() {
        for (drift, jitter, accuracy) in [(1.0, 2.0, 10.0), (3.0, 5.0, 15.0)] {
            var w = WalkBoard(id: "walk_stand1", title: "Walk", now: t0)
            var noise = Noise(drift: drift, jitter: jitter)
            for i in 0...300 {
                let z = noise.next()
                w.add(fix(north: z.north, east: z.east, at: Double(i), accuracy: accuracy), now: t0.addingTimeInterval(Double(i)))
            }
            XCTAssertLessThan(w.meters, 20, "drift \(drift), jitter \(jitter), accuracy \(accuracy): \(w.meters) m")
        }
    }

    /// Slow laps of a 15 m yard: it counts the path (a little under, never over: corners are cut), and a walk still
    /// moving in a small area is never ended as quiet.
    func testASmallYardCountsAndNeverGoesQuiet() {
        var w = WalkBoard(id: "walk_yard01", title: "Walk", now: t0)
        var noise = Noise(drift: 0.8, jitter: 1.5)
        for i in 0...2_400 {
            let s = (0.5 * Double(i)).truncatingRemainder(dividingBy: 60)
            let side = Int(s / 15), r = s.truncatingRemainder(dividingBy: 15)
            let (x, y) = [(r, 0.0), (15, r), (15 - r, 15), (0, 15 - r)][side]
            let z = noise.next()
            w.add(fix(north: y + z.north, east: x + z.east, at: Double(i), accuracy: 6), now: t0.addingTimeInterval(Double(i)))
        }
        XCTAssertEqual(w.meters, 1_200, accuracy: 1_200 * 0.15, "40 minutes at 0.5 m/s: \(w.meters) m")
        XCTAssertLessThanOrEqual(w.meters, 1_200 * 1.02, "never more than walked")
        XCTAssertFalse(w.isQuiet(now: t0.addingTimeInterval(2_400)), "still moving: never quiet")
        XCTAssertEqual(w.moving(at: t0.addingTimeInterval(2_400)), 2_400)
    }
}
