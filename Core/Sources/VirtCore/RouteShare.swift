import Foundation

// A sent walk's map (Tyler, Jan 1, 2027; the contract is docs/walk-send-map.md). The rule: the route leaves the phone
// only when you send a walk to a friend with its map, and it reaches their phone only when they confirm they were with
// you. The page never holds a route: it names a walk and the item it was sent as, and hears one word back. These are
// the rules, tested on Linux; the app's side is App/RouteShare.swift.

/// What the page asks: send a walk's route for the item it was sent as, or fetch the one that came with an item.
public enum RouteShareMessage: Equatable, Sendable {
    case send(id: String, item: String)
    case get(id: String, item: String)

    public static let types: Set<String> = ["walk.route.send", "walk.route.get"]

    /// True for one of these, valid or not (checked before `WalkMessage`, whose types also start with "walk.").
    public static func isMessage(object: Any) -> Bool {
        guard let d = object as? [String: Any], let t = d["type"] as? String else { return false }
        return types.contains(t)
    }

    public static func decode(object: Any) -> RouteShareMessage? {
        guard let d = object as? [String: Any], let t = d["type"] as? String,
              let id = Limits.routeID(d["id"] as? String), let item = RouteShare.item(d["item"] as? String) else { return nil }
        switch t {
        case "walk.route.send": return .send(id: id, item: item)
        case "walk.route.get": return .get(id: id, item: item)
        default: return nil
        }
    }

    public var id: String { switch self { case .send(let id, _), .get(let id, _): return id } }
    public var item: String { switch self { case .send(_, let i), .get(_, let i): return i } }
    var op: String { if case .send = self { return "send" } else { return "get" } }
}

/// The one word the page hears (`kinetic:walk-route`). Never a point.
public struct RouteShareAnswer: Equatable, Sendable {
    public enum State: String, Sendable { case sent, noRoute = "none", stored, gone, failed }
    public var to: RouteShareMessage
    public var state: State

    public init(to: RouteShareMessage, state: State) { self.to = to; self.state = state }

    /// Ids are letters, digits, "_" and "-" only (checked when the message was read), so they can't break out of quotes.
    public var script: String {
        "window.dispatchEvent(new CustomEvent('kinetic:walk-route', { detail: { op: '\(to.op)', id: '\(to.id)', item: '\(to.item)', state: '\(state.rawValue)' } }));"
    }
}

public enum RouteShare {
    /// The one address a route goes to or comes from.
    public static let url = URL(string: PageStart.apiBase + "/live/train/friends/walk-map")!
    public static let version = 1
    public static let maxPoints = 2_000
    public static let maxCharacters = 24_000

    /// The page is told `kineticApp.walkSendMap`: the friends' door, never a guest (nobody to send as).
    public static func tellsPage(door: Door?, guest: Bool) -> Bool { door == .friend && !guest }

    /// An item's id as the server makes them: 8 to 24 of a-z0-9.
    public static func item(_ s: String?) -> String? {
        guard let s, (8...24).contains(s.utf8.count),
              s.utf8.allSatisfy({ (48...57).contains($0) || (97...122).contains($0) }) else { return nil }
        return s
    }

    // MARK: - Sending

    /// The line to send for a kept route: the line Virt draws, thinned to within a meter, encoded. nil when there's
    /// nothing to draw, or when a friend sent it (theirs to keep, never to send on).
    public static func line(of r: KeptRoute) -> String? {
        guard r.received != true, r.drawable else { return nil }
        let full = r.line
        var out = RouteGeometry.simplified(full, tolerance: 1)
        var tolerance = 2.0
        while out.count > maxPoints, tolerance <= 128 {
            out = RouteGeometry.simplified(full, tolerance: tolerance)
            tolerance *= 2
        }
        guard out.count >= 2, out.count <= maxPoints else { return nil }
        let s = Polyline.encode(out)
        return s.utf8.count <= maxCharacters ? s : nil
    }

    public static func body(item: String, line: String) -> Data? {
        try? JSONSerialization.data(withJSONObject: ["v": version, "item": item, "line": line] as [String: Any], options: [.sortedKeys])
    }

    // MARK: - Receiving

    public static func getURL(item: String) -> URL {
        var c = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "item", value: item)]
        return c.url!
    }

    public static func doneBody(item: String) -> Data? {
        try? JSONSerialization.data(withJSONObject: ["item": item], options: [.sortedKeys])
    }

    /// The route in the server's answer, as this phone keeps it: checked as if it were hostile. nil: nothing usable.
    public static func route(from body: Data, id: String, now: Date) -> KeptRoute? {
        guard Limits.routeID(id) != nil, body.count <= maxCharacters * 2 + 1_000,
              let j = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let v = j["v"] as? Int, v == version, let line = j["line"] as? String, line.utf8.count <= maxCharacters,
              let points = Polyline.decode(line, most: maxPoints) else { return nil }
        let r = KeptRoute(id: id, finishedAt: (now.timeIntervalSince1970 * 1000).rounded(), points: points, received: true)
        return r.sane && r.drawable ? r : nil
    }

    // MARK: - What an answer means

    /// A 2xx; `.gone` for a refusal that asking again won't change; `.failed` for no answer, a server that's busy, or a
    /// sign-in that ran out.
    public static func refusal(status: Int) -> RouteShareAnswer.State? {
        if (200...299).contains(status) { return nil }
        if (400...499).contains(status), ![401, 408, 429].contains(status) { return .gone }
        return .failed
    }

    /// Whether what came back may still be kept: the same person is signed in (session and account mark).
    public static func stillTheirs(tokenThen: String, tokenNow: String?, markThen: String, markNow: String?) -> Bool {
        tokenThen == tokenNow && markThen == markNow
    }
}

/// Google's encoded polyline, 5 decimals (about a meter).
public enum Polyline {
    private static let scale = 100_000.0

    public static func encode(_ points: [[Double]]) -> String {
        var out: [UInt8] = []
        var lat = 0, lon = 0
        for p in points where p.count >= 2 && RouteGeometry.plausible(p[0], p[1]) {
            let a = Int((p[0] * scale).rounded()), b = Int((p[1] * scale).rounded())
            put(a - lat, &out)
            put(b - lon, &out)
            lat = a; lon = b
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func put(_ d: Int, _ out: inout [UInt8]) {
        var v = d < 0 ? ~(d << 1) : d << 1
        while v >= 0x20 {
            out.append(UInt8((v & 0x1f) | 0x20) + 63)
            v >>= 5
        }
        out.append(UInt8(v) + 63)
    }

    /// The points, or nil when it isn't one, a coordinate isn't real, or there are more than `most`.
    public static func decode(_ s: String, most: Int) -> [[Double]]? {
        let bytes = Array(s.utf8)
        var i = 0
        func next() -> Int? {
            var v = 0, shift = 0
            while i < bytes.count {
                let c = Int(bytes[i]) - 63
                i += 1
                // a real step is at most 360 degrees: 26 bits with its sign, so six groups of five
                guard (0..<64).contains(c), shift <= 25 else { return nil }
                v |= (c & 0x1f) << shift
                if c < 0x20 { return v & 1 == 1 ? ~(v >> 1) : v >> 1 }
                shift += 5
            }
            return nil
        }
        var out: [[Double]] = []
        var lat = 0, lon = 0
        while i < bytes.count {
            guard out.count < most, let a = next(), let b = next() else { return nil }
            lat += a; lon += b
            let p = [Double(lat) / scale, Double(lon) / scale]
            guard RouteGeometry.plausible(p[0], p[1]) else { return nil }
            out.append(p)
        }
        return out.isEmpty ? nil : out
    }
}
