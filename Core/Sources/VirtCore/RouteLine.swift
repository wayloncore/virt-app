import Foundation

/// The route as it's drawn (Dec 29, 2026: a saved walk looked jagged). GPS wanders a few meters from side to side as you
/// walk, and joining every kept point draws each wobble. For drawing only: points every couple of meters along the
/// route, each the weighted average (a bell curve) of the route a few meters either side of it.
///
/// The kept points and the distance are never touched: distance is WalkBoard's, measured as the walk goes. Both ends stay
/// exactly where they were, a gap (a tunnel, a pause) keeps its straight piece, and a street corner is rounded by about 5 m.
public enum RouteLine {
    /// The bell curve's width along the route, in meters (one standard deviation).
    public static let width: Double = 8
    /// Meters between the points averaged.
    static let step: Double = 2
    /// Two points farther apart than this are a gap: joined straight, never averaged across.
    static let gap: Double = 60
    /// About the most points averaged on one route; a longer one takes longer steps.
    static let most: Double = 20_000

    /// The smooth line through `points` ([lat, lon] each).
    public static func drawn(_ points: [[Double]]) -> [[Double]] {
        let p = points.filter { $0.count >= 2 && RouteGeometry.plausible($0[0], $0[1]) }
        guard p.count > 2 else { return p }
        let k = Haversine.earthRadius * Double.pi / 180
        let lat0 = p[0][0], lon0 = p[0][1]
        let kx = k * max(0.01, cos(lat0 * .pi / 180))
        // north and east of the start, in meters
        let flat: [(n: Double, e: Double)] = p.map { (n: ($0[0] - lat0) * k, e: ($0[1] - lon0) * kx) }
        var runs: [[(n: Double, e: Double)]] = [[flat[0]]]
        var length = 0.0
        for q in flat.dropFirst() {
            let last = runs[runs.count - 1]
            let from = last[last.count - 1]
            let d = hypot(q.n - from.n, q.e - from.e)
            if d > gap {
                runs.append([q])
            } else {
                runs[runs.count - 1].append(q)
                length += d
            }
        }
        let s = max(step, length / most)
        let out: [[Double]] = runs.flatMap { smooth($0, step: s) }.map { [lat0 + $0.n / k, lon0 + $0.e / kx] }
        // points that add nothing to the shape (a straight stretch) go, so the map has less to draw
        return RouteGeometry.simplified(out, tolerance: 0.2)
    }

    /// Closer than this to itself (in meters, along more than three times as much walking), the line is a new pass.
    static let near: Double = 15

    /// A drawn line cut into passes, in the order walked (Jan 1, 2027: "I walked the same place a couple times and it
    /// doesn't show overlapping"): no pass comes back over itself, so drawing each over the ones before it, with an edge,
    /// shows every time round. Only cut, never moved: each pass starts on the point the one before it ended on.
    ///
    /// Where the line comes back near itself, the cut is halfway round since it was last there: the turn of an out and
    /// back, the far side of a lap.
    public static func passes(_ line: [[Double]]) -> [[[Double]]] {
        guard line.count > 2 else { return line.count == 2 ? [line] : [] }
        let k = Haversine.earthRadius * Double.pi / 180
        let kx = k * max(0.01, cos(line[0][0] * .pi / 180))
        let flat: [(n: Double, e: Double)] = line.map { (n: ($0[0] - line[0][0]) * k, e: ($0[1] - line[0][1]) * kx) }
        let length = zip(flat, flat.dropFirst()).reduce(0) { $0 + hypot($1.1.n - $1.0.n, $1.1.e - $1.0.e) }
        // the line again, a point every few meters, and how far along each one is
        let s = max(2 * step, length / most)
        var q = [flat[0]], walked = [0.0], points = [line[0]]
        for i in 1..<line.count {
            let a = flat[i - 1], b = flat[i], d = hypot(b.n - a.n, b.e - a.e)
            let parts = max(1, Int((d / s).rounded(.up)))
            for j in 1...parts {
                let f = Double(j) / Double(parts)
                q.append((n: a.n + (b.n - a.n) * f, e: a.e + (b.e - a.e) * f))
                walked.append(walked[walked.count - 1] + d / Double(parts))
                points.append(j == parts ? line[i] : [line[i - 1][0] + (line[i][0] - line[i - 1][0]) * f,
                                                      line[i - 1][1] + (line[i][1] - line[i - 1][1]) * f])
            }
        }
        // this pass's points by the square they're in, so only the ones nearby are looked at
        struct Square: Hashable { var n: Int, e: Int }
        func square(_ i: Int) -> Square { Square(n: Int((q[i].n / near).rounded(.down)), e: Int((q[i].e / near).rounded(.down))) }
        var here: [Square: [Int]] = [:]
        var cuts = [0]
        for i in q.indices {
            let c = square(i)
            var met = -1
            for dn in -1...1 {
                for de in -1...1 {
                    for j in here[Square(n: c.n + dn, e: c.e + de)] ?? []
                    where j > met && walked[i] - walked[j] > 3 * near && hypot(q[i].n - q[j].n, q[i].e - q[j].e) < near { met = j }
                }
            }
            if met >= 0 {
                let half = (walked[i] + walked[met]) / 2
                let cut = (met + 1..<i).min { abs(walked[$0] - half) < abs(walked[$1] - half) } ?? i
                cuts.append(cut)
                here = [:]
                for j in cut..<i { here[square(j), default: []].append(j) }
            }
            here[c, default: []].append(i)
        }
        cuts.append(q.count - 1)
        return zip(cuts, cuts.dropFirst()).filter { $0 < $1 }.map { RouteGeometry.simplified(Array(points[$0...$1]), tolerance: 0.2) }
    }

    private static func smooth(_ run: [(n: Double, e: Double)], step: Double) -> [(n: Double, e: Double)] {
        guard run.count > 2 else { return run }
        var q = [run[0]]
        for (a, b) in zip(run, run.dropFirst()) {
            let parts = max(1, Int((hypot(b.n - a.n, b.e - a.e) / step).rounded(.up)))
            for i in 1...parts {
                let f = Double(i) / Double(parts)
                q.append((n: a.n + (b.n - a.n) * f, e: a.e + (b.e - a.e) * f))
            }
        }
        let reach = max(1, Int(3 * width / step))
        let weights: [Double] = (0...reach).map { i in
            let d = Double(i) * step / width
            return exp(-d * d / 2)
        }
        return q.indices.map { i in
            // the same reach both ways, shorter near an end, so the ends stay put
            let r = min(reach, i, q.count - 1 - i)
            var n = q[i].n, e = q[i].e, total = 1.0
            if r > 0 {
                for j in 1...r {
                    let w = weights[j]
                    n += w * (q[i - j].n + q[i + j].n)
                    e += w * (q[i - j].e + q[i + j].e)
                    total += 2 * w
                }
            }
            return (n: n / total, e: e / total)
        }
    }
}
