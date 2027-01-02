import XCTest
@testable import VirtCore

/// The line drawn (Dec 29, 2026: "very jagged"): smoother, on the path, and never touching the kept points or distance.
final class RouteLineTests: XCTestCase {
    let lat0 = 37.3349, lon0 = -122.0090
    let k = 111_195.08
    var kx: Double { k * cos(lat0 * .pi / 180) }

    func at(_ n: Double, _ e: Double) -> [Double] { [lat0 + n / k, lon0 + e / kx] }
    func north(_ p: [Double]) -> Double { (p[0] - lat0) * k }
    func east(_ p: [Double]) -> Double { (p[1] - lon0) * kx }

    /// Degrees turned per 100 m: how jagged a line is.
    func turning(_ p: [[Double]]) -> Double {
        var turned = 0.0, length = 0.0
        for i in 1..<(p.count - 1) {
            let a = atan2(east(p[i]) - east(p[i - 1]), north(p[i]) - north(p[i - 1]))
            let b = atan2(east(p[i + 1]) - east(p[i]), north(p[i + 1]) - north(p[i]))
            let d = abs(b - a)
            turned += min(d, 2 * .pi - d) * 180 / .pi
            length += RouteGeometry.meters(p[i], p[i + 1])
        }
        return length > 0 ? turned / length * 100 : 0
    }

    /// A straight kilometer with a 3 m wobble from side to side: near straight when drawn, on the path, same ends.
    func testAZigzagDrawsSmooth() {
        let p = (0...250).map { at(Double($0) * 4, $0 % 2 == 0 ? 1.5 : -1.5) }
        let line = RouteLine.drawn(p)
        XCTAssertGreaterThan(turning(p), 1_000)
        XCTAssertLessThan(turning(line), 60)
        XCTAssertEqual(line.first, p.first)
        XCTAssertEqual(RouteGeometry.meters(line[line.count - 1], p[p.count - 1]), 0, accuracy: 0.01)
        for q in line { XCTAssertLessThan(abs(east(q)), 1.6) }
    }

    /// A street corner stays a corner: the line passes within 6 m of it, and the streets don't move.
    func testACornerStaysACorner() {
        let p = (0...25).map { at(Double($0) * 4, 0) } + (1...25).map { at(100, Double($0) * 4) }
        let line = RouteLine.drawn(p)
        XCTAssertLessThan(RouteGeometry.distance(from: at(100, 0), toLine: line), 6)
        XCTAssertLessThan(RouteGeometry.distance(from: at(50, 0), toLine: line), 0.3)
        XCTAssertLessThan(RouteGeometry.distance(from: at(100, 50), toLine: line), 0.3)
    }

    /// A gap keeps its straight piece: nothing is averaged across it.
    func testAGapStaysStraight() {
        let p = (0...20).map { at(Double($0) * 4, 0) } + (0...20).map { at(300 + Double($0) * 4, 200) }
        let line = RouteLine.drawn(p)
        XCTAssertLessThan(RouteGeometry.distance(from: at(80, 0), toLine: line), 0.01)
        XCTAssertLessThan(RouteGeometry.distance(from: at(300, 200), toLine: line), 0.01)
    }

    func testOddRoutes() {
        XCTAssertEqual(RouteLine.drawn([]), [])
        XCTAssertEqual(RouteLine.drawn([at(0, 0)]).count, 1)
        XCTAssertEqual(RouteLine.drawn([at(0, 0), at(10, 0)]).count, 2)
        let same = RouteLine.drawn([[Double]](repeating: at(5, 5), count: 50))
        XCTAssertTrue(same.allSatisfy { $0.allSatisfy(\.isFinite) })
        XCTAssertEqual(RouteLine.drawn([[.nan, 0], [1], at(0, 0), at(4, 0)]).count, 2, "damaged points are left out")
        // [lat, lon, time, meters], as the walk's own file holds them
        XCTAssertEqual(RouteLine.drawn((0...10).map { at(Double($0) * 4, 0) + [Double($0), 0] }).first?.count, 2)
    }

    // MARK: - The same place more than once (Jan 1, 2027)

    func length(_ p: [[Double]]) -> Double { zip(p, p.dropFirst()).reduce(0) { $0 + RouteGeometry.meters($1.0, $1.1) } }

    /// The corners of a walk in meters, with a point every 4 m or so.
    func walk(_ way: [(Double, Double)]) -> [[Double]] {
        var out = [at(way[0].0, way[0].1)]
        for (a, b) in zip(way, way.dropFirst()) {
            let n = max(1, Int((hypot(b.0 - a.0, b.1 - a.1) / 4).rounded()))
            for i in 1...n { out.append(at(a.0 + (b.0 - a.0) * Double(i) / Double(n), a.1 + (b.1 - a.1) * Double(i) / Double(n))) }
        }
        return out
    }

    func circle(_ r: Double, east x: Double = 0, from: Double = 0, turns: Double) -> [(Double, Double)] {
        (0...Int(abs(turns) * 48)).map { i in
            let a = from + (turns < 0 ? -1 : 1) * Double(i) * .pi / 24
            return (r * sin(a), x + r * cos(a))
        }
    }

    /// Straight out and back and out again is three passes, never one straight line: every turn stays, at any tolerance,
    /// and a walk long enough to be thinned keeps them too.
    func testTurningRoundIsNeverSimplifiedAway() {
        let street = [(0.0, 0.0), (200.0, 50.0), (0.0, 0.0), (200.0, 50.0)]
        let p = walk(street)
        for tolerance in [0.2, 1, 5] {
            let s = RouteGeometry.simplified(p, tolerance: tolerance)
            XCTAssertEqual(s.count, 4, "the two ends and the two turns")
            XCTAssertEqual(length(s), length(p), accuracy: 0.5)
        }
        let long = walk((0...8).map { $0 % 2 == 0 ? (0, 0) : (200, 50) })
        let thin = RouteGeometry.thinned(long, to: 20)
        XCTAssertEqual(thin.count, 9)
        XCTAssertEqual(length(thin), length(long), accuracy: 0.5)
        // turning back short of where you started, and past it
        let short = walk([(0, 0), (100, 0), (40, 0), (160, 0), (-30, 0), (90, 0)])
        XCTAssertEqual(RouteGeometry.simplified(short, tolerance: 0.2).map { north($0).rounded() }, [0, 100, 40, 160, -30, 90])
    }

    /// Each walk's drawn line is as long as the walk (within 5 percent; the smoothing rounds corners and turns), and its
    /// passes are that same line: whole, in order, each starting where the last ended, and none coming back over itself.
    func testEveryTimeRoundIsDrawn() {
        let lap = [(0.0, 0.0), (0.0, 110.0), (75.0, 110.0), (75.0, 0.0)]
        let walks: [(name: String, way: [(Double, Double)], passes: ClosedRange<Int>, turns: [(Double, Double)])] = [
            ("out and back and out", [(0, 0), (200, 0), (0, 0), (200, 0)], 3...3, [(200, 0), (0, 0)]),
            ("three laps of a block", lap + lap + lap + [(0, 0)], 4...7, []),
            ("twice around a pond", circle(32, turns: 2), 3...5, []),
            ("a figure eight", circle(35, east: -35, turns: 1) + circle(35, east: 35, from: .pi, turns: -1), 2...4, []),
        ]
        for w in walks {
            let p = walk(w.way), line = RouteLine.drawn(p), passes = RouteLine.passes(line)
            XCTAssertEqual(length(line) / length(p), 1, accuracy: 0.05, w.name)
            XCTAssertEqual(passes.reduce(0) { $0 + length($1) }, length(line), accuracy: 1, w.name)
            XCTAssertTrue(w.passes.contains(passes.count), "\(w.name): \(passes.count)")
            XCTAssertEqual(passes.first?.first, line.first, w.name)
            XCTAssertEqual(passes.last?.last, line.last, w.name)
            for (a, b) in zip(passes, passes.dropFirst()) { XCTAssertEqual(a.last, b.first, w.name) }
            for t in w.turns {
                XCTAssertTrue(passes.dropLast().contains { RouteGeometry.meters($0[$0.count - 1], at(t.0, t.1)) < 10 }, "\(w.name): a pass ends at the turn")
            }
            for q in passes { XCTAssertEqual(RouteLine.passes(q).count, 1, "\(w.name): a pass never comes back over itself") }
            for q in line { XCTAssertLessThan(passes.map { RouteGeometry.distance(from: q, toLine: $0) }.min() ?? 9, 0.3, "\(w.name): never moved") }
        }
    }

    /// Two passes a few meters apart stay a few meters apart, and a walk that never repeats itself is one pass.
    func testPassesAreNeverPulledTogether() {
        let p = walk([(0, 0), (200, 0), (200, 3), (0, 3)])
        let passes = RouteLine.passes(RouteLine.drawn(p))
        XCTAssertEqual(passes.count, 2)
        XCTAssertEqual(RouteGeometry.distance(from: at(100, 0), toLine: passes[0]), 0, accuracy: 0.2)
        XCTAssertEqual(RouteGeometry.distance(from: at(100, 3), toLine: passes[1]), 0, accuracy: 0.2)
        XCTAssertEqual(RouteLine.passes(RouteLine.drawn(walk([(0, 0), (300, 0), (300, 200), (500, 200)]))).count, 1)
        XCTAssertEqual(RouteLine.passes([]).count, 0)
        XCTAssertEqual(RouteLine.passes([at(0, 0)]).count, 0)
        XCTAssertEqual(RouteLine.passes([at(0, 0), at(9, 0)]), [[at(0, 0), at(9, 0)]])
        XCTAssertEqual(RouteLine.passes([[Double]](repeating: at(5, 5), count: 50)).count, 1)
    }

    /// Kept routes from any build draw smooth, and the file's own points and meters stay as they were.
    func testAKeptRouteIsNeverRewritten() throws {
        let p = (0...100).map { at(Double($0) * 4, $0 % 2 == 0 ? 2 : -2) }
        let r = KeptRoute(id: "walk_1795021200", finishedAt: 1, points: p, meters: 400)
        XCTAssertLessThan(turning(r.line), turning(p) / 10)
        XCTAssertEqual(r.points, p)
        XCTAssertEqual(KeptRoute.decode(r.encoded()), r)
        let o = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(r.encoded())) as? [String: Any])
        XCTAssertNil(o["line"], "only ever worked out, never saved")
    }

    /// Paused, GPS is turned down: silence isn't a lost signal, and doesn't end the walk for 2 hours.
    func testPausedIsNotALostSignal() {
        let t0 = Date(timeIntervalSince1970: 1_795_021_200)
        func s(_ n: Double) -> Date { t0.addingTimeInterval(n) }
        var w = WalkBoard(id: "walk_paused01", title: "Walk", now: t0)
        let fix = { (n: Double, acc: Double) in WalkFix(latitude: self.lat0 + 1.4 * n / self.k, longitude: self.lon0, accuracy: acc, at: s(n), speed: 1.4, speedAccuracy: 0.5) }
        for i in 0...20 { w.add(fix(Double(i), 5), now: s(Double(i))) }
        XCTAssertEqual(w.accuracy(now: s(40)), "weak", "running, silence may be a lost signal")
        XCTAssertEqual(w.accuracy(now: s(200)), "none")
        w.pause(now: s(210))
        w.add(fix(220, 100), now: s(220))
        XCTAssertEqual(w.accuracy(now: s(220)), "good")
        XCTAssertFalse(w.isQuiet(now: s(220 + WalkBoard.quietLimit)))
        XCTAssertTrue(w.isQuiet(now: s(220 + WalkBoard.pausedQuietLimit)))
    }
}
