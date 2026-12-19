import Foundation

/// The walk's one smoother (Dec 18, 2026, accuracy first): a small Kalman filter on position and velocity, each axis on
/// its own, in meters from where the walk started. Each fix pulls in by its accuracy; iOS's Doppler speed and course,
/// when given, set the velocity, so the line keeps up with the walker and follows corners and curves instead of
/// cutting them. Plain numbers, kept on the phone with the walk, never sent.
public struct WalkFilter: Codable, Equatable, Sendable {
    /// How much a walker's velocity may change, per second (the filter's one setting).
    public static let wander: Double = 0.3

    public struct Axis: Codable, Equatable, Sendable {
        public var p: Double, v: Double
        public var pp: Double, pv: Double, vv: Double

        mutating func predict(_ dt: Double) {
            let q = WalkFilter.wander
            p += v * dt
            pp += dt * 2 * pv + dt * dt * vv + q * dt * dt * dt / 3
            pv += dt * vv + q * dt * dt / 2
            vv += q * dt
        }

        mutating func position(_ z: Double, variance r: Double) {
            let s = pp + r
            guard s > 0 else { return }
            let k0 = pp / s, k1 = pv / s, y = z - p
            p += k0 * y
            v += k1 * y
            (pp, pv, vv) = ((1 - k0) * pp, (1 - k0) * pv, vv - k1 * pv)
        }

        mutating func velocity(_ z: Double, variance r: Double) {
            let s = vv + r
            guard s > 0 else { return }
            let k0 = pv / s, k1 = vv / s, y = z - v
            p += k0 * y
            v += k1 * y
            (pp, pv, vv) = (pp - k0 * pv, (1 - k1) * pv, (1 - k1) * vv)
        }

        var sane: Bool { [p, v, pp, pv, vv].allSatisfy(\.isFinite) && pp >= 0 && vv >= 0 }
    }

    public var latitude0: Double
    public var longitude0: Double
    public var north: Axis
    public var east: Axis
    public var at: Date

    static let metersPerDegree = Haversine.earthRadius * Double.pi / 180

    public init(_ fix: WalkFix) {
        latitude0 = fix.latitude
        longitude0 = fix.longitude
        let r = fix.accuracy * fix.accuracy
        north = Axis(p: 0, v: 0, pp: r, pv: 0, vv: 4)
        east = Axis(p: 0, v: 0, pp: r, pv: 0, vv: 4)
        at = fix.at
    }

    private var eastScale: Double { Self.metersPerDegree * max(0.01, cos(latitude0 * .pi / 180)) }

    /// Takes one fix (already checked by the board).
    public mutating func update(_ fix: WalkFix) {
        let dt = max(0, min(600, fix.at.timeIntervalSince(at)))
        at = fix.at
        north.predict(dt)
        east.predict(dt)
        let r = fix.accuracy * fix.accuracy
        north.position((fix.latitude - latitude0) * Self.metersPerDegree, variance: r)
        east.position((fix.longitude - longitude0) * eastScale, variance: r)
        if let speed = fix.speed, let course = fix.course {
            let c = course * .pi / 180
            let r = pow(fix.speedAccuracy ?? 1, 2)
            north.velocity(speed * cos(c), variance: r)
            east.velocity(speed * sin(c), variance: r)
        }
    }

    /// Standing still: the velocity is zero.
    public mutating func stop() {
        north.v = 0
        east.v = 0
    }

    /// Where the smoothed line is now.
    public var position: WalkFix {
        WalkFix(latitude: latitude0 + north.p / Self.metersPerDegree, longitude: longitude0 + east.p / eastScale,
                accuracy: spread, at: at)
    }

    /// The smoothed position's own spread, in meters (one standard deviation, the larger axis).
    public var spread: Double { sqrt(max(north.pp, east.pp, 0)) }

    var sane: Bool {
        latitude0.isFinite && longitude0.isFinite && abs(latitude0) <= 90 && abs(longitude0) <= 180 && north.sane && east.sane
            && Limits.sane(at)
    }
}

/// A pedometer count and when it came.
public struct StepMark: Codable, Equatable, Sendable {
    public var at: Date
    public var count: Int
}
