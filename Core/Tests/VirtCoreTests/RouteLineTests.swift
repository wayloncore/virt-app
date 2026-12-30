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
    func testPausedAndStandingStillAreNotALostSignal() {
        let t0 = Date(timeIntervalSince1970: 1_795_021_200)
        func s(_ n: Double) -> Date { t0.addingTimeInterval(n) }
        var w = WalkBoard(id: "walk_paused01", title: "Walk", now: t0)
        let fix = { (n: Double, acc: Double) in WalkFix(latitude: self.lat0 + 1.4 * n / self.k, longitude: self.lon0, accuracy: acc, at: s(n), speed: 1.4, speedAccuracy: 0.5) }
        for i in 0...20 { w.add(fix(Double(i), 5), now: s(Double(i))) }
        XCTAssertEqual(w.accuracy(now: s(40)), "weak", "no pedometer: silence may be a lost signal")
        w.setSteps(30, at: s(19))
        XCTAssertEqual(w.accuracy(now: s(200)), "good", "standing still: no steps, no fix expected")
        w.setSteps(60, at: s(199))
        XCTAssertEqual(w.accuracy(now: s(200)), "none", "walking on with no fix: lost")
        w.pause(now: s(210))
        w.add(fix(220, 100), now: s(220))
        XCTAssertEqual(w.accuracy(now: s(220)), "good")
        XCTAssertFalse(w.isQuiet(now: s(220 + WalkBoard.quietLimit)))
        XCTAssertTrue(w.isQuiet(now: s(220 + WalkBoard.pausedQuietLimit)))
    }
}
