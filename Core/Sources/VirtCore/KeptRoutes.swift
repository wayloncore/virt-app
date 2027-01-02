import Foundation

// Walk or run's kept routes (Tyler, Dec 18, 2026: "I want the route kept"; the contract is docs/walk-bridge.md).
// The route is kept after the walk, on this phone. It leaves only when the person sends the walk to a friend with its map
// (Jan 1, 2027; RouteShare.swift, docs/walk-send-map.md): never in the page's storage, never to an AI or anyone else. The page gets numbers, plus a picture it can show in an <img> but whose pixels its scripts
// can't read. These are the rules, tested on Linux; the app's side is App/Routes.swift.
//
// Where it lives: Application Support/Walks/
// - finished/<account mark>/<id>.json: a finished walk's route, until the page says Save walk (`walk.keep`), Discard
//   (`walk.discard`), or 24 hours pass with neither.
// - kept/<account mark>/<id>.json: kept, until the person deletes the walk in History (`walk.delete`) or deletes
//   their account.
// - beside each, its pictures (<id>.<theme>.<w>x<h>.png), made on the phone and deleted with it: Apple's map with one
//   line and a small plain dot at each end, nothing else (Tyler, Dec 18, 12:40 PM: "just simple").
// Every file is written "until first unlock" (completeUntilFirstUserAuthentication). Device backups may carry them.
// Never logged, never in UserDefaults; sent only by RouteShare.

/// Whose routes: the account mark, a salted SHA-256 (64 hex), never a token. A sign-out keeps an account's routes
/// under its mark; another account on the phone has another mark and never sees them.
public enum RouteOwner {
    /// From the Apple ID's user identifier (`ASAuthorizationAppleIDCredential.user`), the same every time that Apple
    /// ID signs in to Virt on any of its sessions. Kept on the session (`FriendSession.accountMark`).
    public static func appleMark(user: String) -> String? {
        let u = user.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !u.isEmpty, u.count <= 1_000 else { return nil }
        return SHA256Hex.of("virt-account:apple:" + u)
    }

    /// From the address an email sign-in's code went to (Dec 31, 2026), the same every time that address signs in:
    /// trimmed and lowercased, salted and hashed like the Apple mark, never the address itself. Used only until the
    /// server names the account (`marked`).
    public static func emailMark(_ email: String) -> String? {
        let e = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !e.isEmpty, e.count <= 254 else { return nil }
        return SHA256Hex.of("virt-account:email:" + e)
    }

    /// For a session signed in before this build (no `accountMark`): from the session's own line, so it stays the
    /// same when an old session is swapped for a Virt one (the swapped one's `from` is the old one's swap mark).
    public static func sessionMark(_ s: FriendSession) -> String {
        SHA256Hex.of("virt-account:session:" + (s.from ?? SessionItems.swapMark(of: s.token)))
    }

    /// From the server's own account id (`account.id` in the sign-in, exchange and `me` answers; the website's
    /// `publicVirtAccount`), the same for every session of that account: the mark used once it's known. `path` keeps
    /// Virt's ids and the old path's apart ("virt" or "players").
    public static func idMark(_ id: String, path: String) -> String? {
        let i = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !i.isEmpty, i.count <= 200 else { return nil }
        return SHA256Hex.of("virt-account:\(path):" + i)
    }

    /// The account id in an answer's `account` (a string or a number), if it has one.
    public static func accountID(in body: Data) -> String? {
        let j = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let id = (j?["account"] as? [String: Any])?["id"]
        if let s = id as? String { return s }
        if let n = id as? Int { return String(n) }
        return nil
    }

    /// A session with its account's mark from an answer that names the account (left as it was when it doesn't).
    public static func marked(_ s: FriendSession, answer body: Data) -> FriendSession {
        guard !s.isOwner, let id = accountID(in: body), let m = idMark(id, path: s.isVirt ? "virt" : "players"),
              m != s.accountMark else { return s }
        var out = s
        // the mark it had (an Apple mark) moves under the new one; its session line is always among its marks
        out.accountMark = m
        out.marksBefore = before(out, adding: [s.accountMark].compactMap { $0 })
        return out
    }

    /// A session's earlier marks with `more` added: no repeats, never its own mark now, at most 8.
    public static func before(_ s: FriendSession, adding more: [String]) -> [String]? {
        let now = s.accountMark
        var out: [String] = []
        for m in (s.marksBefore ?? []) + more where isMark(m) && m != now && !out.contains(m) { out.append(m) }
        return out.isEmpty ? nil : Array(out.suffix(8))
    }

    /// The test build's studio door (Tyler's; Release never opens it).
    public static let studioMark = SHA256Hex.of("virt-account:studio")
    /// Tyler's owner session: one fixed mark, whichever session or Apple sign-in made it.
    public static let ownerMark = SHA256Hex.of("virt-account:owner")

    /// The mark for whoever is signed in now; nil with nobody signed in, or for a guest (a guest's walk keeps no route).
    public static func mark(door: Door?, guest: Bool, session: FriendSession?) -> String? {
        guard let door, !guest else { return nil }
        switch door {
        case .tyler: return studioMark
        case .friend:
            guard let s = session else { return nil }
            return mark(of: s)
        }
    }

    /// The mark a session keeps routes under: the owner's, the account's, or (signed in before account marks) one from
    /// the session's own line.
    public static func mark(of s: FriendSession) -> String {
        if s.isOwner { return ownerMark }
        if let m = s.accountMark, isMark(m) { return m }
        return sessionMark(s)
    }

    /// Every mark this session may have kept routes under: its mark now first, then the ones before it (routes under
    /// those move to the first at launch, `RouteStore.adopt`; Delete account deletes them all).
    public static func marks(of s: FriendSession) -> [String] {
        var out = [mark(of: s)]
        for m in [s.accountMark, sessionMark(s)].compactMap({ $0 }) + (s.marksBefore ?? []) where isMark(m) && !out.contains(m) {
            out.append(m)
        }
        return out
    }

    /// 64 lowercase hex: a mark (and a safe folder name).
    public static func isMark(_ s: String) -> Bool {
        s.utf8.count == 64 && s.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

/// A finished or kept route, as its file holds it. Version 1; every field after `points` is optional, and fields are
/// only ever added.
public struct KeptRoute: Codable, Equatable, Sendable {
    public static let version = 1
    /// The most points kept (a longer route keeps every nth, ends included).
    public static let maxPoints = 20_000

    public var v: Int
    public var id: String
    /// When Virt wrote it (epoch ms): the 24-hour rule for a finished route nobody answered.
    public var finishedAt: Double
    /// [latitude, longitude] in order, rounded to 6 places (about 10 cm).
    public var points: [[Double]]
    public var unit: String?
    public var startedAt: Double?
    public var endedAt: Double?
    public var meters: Double?
    public var seconds: Int?
    /// A friend sent it with their walk (Jan 1, 2027; RouteShare.swift): its points are already the drawn line, and it's
    /// never sent on. Left out for a route of this person's own. A build before reads the file without it.
    public var received: Bool?

    public init(id: String, finishedAt: Double, points: [[Double]], unit: String? = nil,
                startedAt: Double? = nil, endedAt: Double? = nil, meters: Double? = nil, seconds: Int? = nil,
                received: Bool? = nil) {
        v = Self.version
        self.id = id; self.finishedAt = finishedAt; self.points = points; self.unit = unit
        self.startedAt = startedAt; self.endedAt = endedAt; self.meters = meters; self.seconds = seconds
        self.received = received
    }

    /// The route of a walk that just ended, from the board and its fixes on the phone ([lat, lon, t, meters] each;
    /// older entries have three numbers). nil when the walk's id can't name a file (an older page's id).
    public static func make(board: WalkBoard, route: [[Double]], now: Date) -> KeptRoute? {
        guard let id = Limits.routeID(board.id) else { return nil }
        var points = route.compactMap { e -> [Double]? in
            guard e.count >= 2, RouteGeometry.plausible(e[0], e[1]) else { return nil }
            return [RouteGeometry.round6(e[0]), RouteGeometry.round6(e[1])]
        }
        points = RouteGeometry.thinned(points, to: maxPoints)
        let ms: (Date?) -> Double? = { $0.map { ($0.timeIntervalSince1970 * 1000).rounded() } }
        return KeptRoute(id: id, finishedAt: ms(now) ?? 0, points: points, unit: board.unit?.rawValue, startedAt: ms(board.startedAt), endedAt: ms(board.endedAt ?? now),
                         meters: board.meters.rounded(), seconds: Int(board.moving(at: board.endedAt ?? now).rounded()))
    }

    /// Enough to draw: two points at least 5 m apart.
    public var drawable: Bool {
        guard let a = points.first, points.count >= 2 else { return false }
        return points.contains { RouteGeometry.meters(a, $0) >= 5 }
    }

    /// The line to draw: the kept points smoothed (RouteLine). Worked out each time, never written back, so walks kept by
    /// earlier builds draw smooth too and their files stay as they were.
    public var line: [[Double]] { received == true ? points : RouteLine.drawn(points) }

    /// The same line as its passes, each drawn over the ones before it (RouteLine.passes).
    public var passes: [[[Double]]] { RouteLine.passes(line) }

    /// Every number usable and every list inside its cap; anything else is a damaged file (deleted at launch).
    public var sane: Bool {
        guard v >= 1, Limits.routeID(id) != nil, finishedAt.isFinite, finishedAt >= 0, finishedAt <= Limits.latestMs,
              points.count <= Self.maxPoints else { return false }
        return points.allSatisfy { $0.count >= 2 && RouteGeometry.plausible($0[0], $0[1]) }
    }

    public func encoded() -> Data? { try? JSONEncoder().encode(self) }

    /// A usable route from its file, or nil (damaged, or not one).
    public static func decode(_ data: Data?) -> KeptRoute? {
        guard let data, let r = try? JSONDecoder().decode(KeptRoute.self, from: data), r.sane else { return nil }
        return r
    }
}

/// Points and distances on the route.
public enum RouteGeometry {
    public static func plausible(_ lat: Double, _ lon: Double) -> Bool {
        lat.isFinite && lon.isFinite && abs(lat) <= 90 && abs(lon) <= 180
    }

    public static func round6(_ x: Double) -> Double { (x * 1_000_000).rounded() / 1_000_000 }

    /// Meters between two [lat, lon] points.
    public static func meters(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count >= 2, b.count >= 2 else { return 0 }
        return Haversine.meters(WalkFix(latitude: a[0], longitude: a[1], accuracy: 0, at: Date(timeIntervalSince1970: 0)),
                                WalkFix(latitude: b[0], longitude: b[1], accuracy: 0, at: Date(timeIntervalSince1970: 0)))
    }

    /// At most `n` points, keeping the route's shape (Tyler, Dec 18: "dont straighten the lines"): nothing is dropped
    /// until the cap, then Douglas-Peucker at the smallest tolerance that fits, 5 m at most, so corners and curves stay.
    public static func thinned(_ p: [[Double]], to n: Int) -> [[Double]] {
        guard p.count > n, n >= 2 else { return p }
        var out = p
        for tolerance in [0.5, 1, 2, 3, 5] {
            out = simplified(p, tolerance: tolerance)
            if out.count <= n { break }
        }
        return out
    }

    /// Douglas-Peucker (iterative): the points within `tolerance` meters of the line between the ones kept go. Going back
    /// along that line counts as leaving it: out and back and out again on one straight street is three passes, and each
    /// place you turned round stays (Jan 1, 2027).
    static func simplified(_ p: [[Double]], tolerance: Double) -> [[Double]] {
        guard p.count > 2 else { return p }
        var keep = [Bool](repeating: false, count: p.count)
        keep[0] = true
        keep[p.count - 1] = true
        var stack = [(0, p.count - 1)]
        while let (a, b) = stack.popLast() {
            guard b > a + 1 else { continue }
            var worst = 0.0, at = a
            // how far along from a to b the walk has got, and where
            var far = 0.0, farAt = a
            for i in (a + 1)..<b {
                let d = distance(from: p[i], toSegment: p[a], p[b])
                if d > worst { worst = d; at = i }
                let t = along(p[i], from: p[a], to: p[b])
                if t > far { far = t; farAt = i }
                if farAt > a, far - t > worst { worst = far - t; at = farAt }
            }
            if worst > tolerance {
                keep[at] = true
                stack.append((a, at))
                stack.append((at, b))
            }
        }
        return p.indices.filter { keep[$0] }.map { p[$0] }
    }

    /// Meters along the way from `a` to `b` that a point is (0 when they're the same place).
    static func along(_ q: [Double], from a: [Double], to b: [Double]) -> Double {
        let k = Haversine.earthRadius * Double.pi / 180, c = cos(a[0] * .pi / 180)
        let bx = (b[1] - a[1]) * k * c, by = (b[0] - a[0]) * k
        let len = hypot(bx, by)
        return len > 0 ? ((q[1] - a[1]) * k * c * bx + (q[0] - a[0]) * k * by) / len : 0
    }

    /// Meters from a point to a segment, on a flat local projection (fine at a walk's scale).
    static func distance(from q: [Double], toSegment a: [Double], _ b: [Double]) -> Double {
        let k = Haversine.earthRadius * Double.pi / 180, c = cos(a[0] * .pi / 180)
        let bx = (b[1] - a[1]) * k * c, by = (b[0] - a[0]) * k
        let qx = (q[1] - a[1]) * k * c, qy = (q[0] - a[0]) * k
        let len = bx * bx + by * by
        let t = len > 0 ? max(0, min(1, (qx * bx + qy * by) / len)) : 0
        return hypot(qx - t * bx, qy - t * by)
    }

    /// Meters from a point to the nearest part of a line.
    public static func distance(from q: [Double], toLine line: [[Double]]) -> Double {
        guard let first = line.first else { return .infinity }
        guard line.count > 1 else { return distance(from: q, toSegment: first, first) }
        return zip(line, line.dropFirst()).map { distance(from: q, toSegment: $0, $1) }.min() ?? .infinity
    }

    /// The box around the points: south, north, west, east. nil with none.
    public static func bounds(_ points: [[Double]]) -> (south: Double, north: Double, west: Double, east: Double)? {
        let ok = points.filter { $0.count >= 2 && plausible($0[0], $0[1]) }
        guard let first = ok.first else { return nil }
        var s = first[0], n = first[0], w = first[1], e = first[1]
        for p in ok.dropFirst() {
            s = min(s, p[0]); n = max(n, p[0]); w = min(w, p[1]); e = max(e, p[1])
        }
        return (s, n, w, e)
    }
}

/// What Virt does with route files: the folders, the names, what goes at launch, and the page's answers.
public enum RoutePlan {
    public enum Folder: String, CaseIterable, Sendable { case finished, kept }

    /// A finished route nobody answered (no Save walk, no Discard) goes after this long.
    public static let answerWindow: TimeInterval = 24 * 60 * 60

    public static func fileName(id: String) -> String { id + ".json" }

    public static func pictureName(_ r: RoutePicture.Request) -> String {
        "\(r.id).\(r.theme.rawValue).\(r.width)x\(r.height).passes.png"
    }

    /// The names builds before used (the jagged line, then the smooth one that hid a second pass): such a picture is never
    /// served, and it goes once the new one is made.
    public static func olderPictureNames(_ r: RoutePicture.Request) -> [String] {
        ["", ".smooth"].map { "\(r.id).\(r.theme.rawValue).\(r.width)x\(r.height)\($0).png" }
    }

    /// The route id a file in a mark's folder belongs to (the part before its first "."), or nil when the name isn't
    /// one of Virt's.
    public static func routeID(ofFile name: String) -> String? {
        guard let dot = name.firstIndex(of: ".") else { return nil }
        return Limits.routeID(String(name[..<dot]))
    }

    /// The files of one route in a listing: its JSON and its pictures.
    public static func files(of id: String, in names: [String]) -> [String] {
        names.filter { routeID(ofFile: $0) == id }
    }

    /// What goes from one mark's folder, given its file names and each route's `finishedAt` as its file says (nil:
    /// unreadable). A finished route nobody answered within 24 hours (or one stamped more than a day ahead: a clock
    /// that went back), a damaged route, a picture with no route beside it, and anything that isn't Virt's.
    /// A kept route is never deleted for its age.
    public static func cleanup(folder: Folder, names: [String], finishedAt: (String) -> Date?, now: Date) -> [String] {
        var gone: [String] = []
        var routes = Set<String>()
        for n in names where n.hasSuffix(".json") {
            if let r = routeID(ofFile: n), n == fileName(id: r) { routes.insert(r) }
        }
        var dropped = Set<String>()
        for r in routes {
            guard let at = finishedAt(r) else { dropped.insert(r); continue }
            if folder == .finished {
                let age = now.timeIntervalSince(at)
                if age > answerWindow || age < -answerWindow { dropped.insert(r) }
            }
        }
        for n in names {
            guard let r = routeID(ofFile: n) else { gone.append(n); continue }
            if dropped.contains(r) || !routes.contains(r) { gone.append(n); continue }
            if n != fileName(id: r), !n.hasSuffix(".png") { gone.append(n) }
        }
        return gone
    }

    /// `walk.keep`: the finished route moves to kept. Already kept: nothing. Neither: nothing to keep (the page
    /// shows no map for it).
    /// The pictures' cache is bounded: past `pictureLimit` bytes in all, the pictures of the oldest routes go first
    /// until they're under `pictureTarget`. A picture is only ever a copy (it's drawn again when it's asked for).
    public static let pictureLimit = 48 * 1_024 * 1_024
    public static let pictureTarget = 24 * 1_024 * 1_024

    /// Which cached pictures go: each with its route's `finishedAt` (epoch ms) and its size in bytes.
    public static func picturesToDrop(_ pictures: [(name: String, finishedAt: Double, bytes: Int)]) -> [String] {
        var total = pictures.reduce(0) { $0 + max(0, $1.bytes) }
        guard total > pictureLimit else { return [] }
        var out: [String] = []
        for p in pictures.sorted(by: { ($0.finishedAt, $0.name) < ($1.finishedAt, $1.name) }) {
            guard total > pictureTarget else { break }
            out.append(p.name)
            total -= max(0, p.bytes)
        }
        return out
    }

    public enum KeepStep: Equatable, Sendable { case move, already, missing }

    public static func keep(inFinished: Bool, inKept: Bool) -> KeepStep {
        if inFinished { return .move }
        return inKept ? .already : .missing
    }
}

/// The route's picture: `virt-app://route/<id>.png?theme=dark|light&w=<px>` (and an optional `h`), served by the
/// app's scheme handler from the signed-in account's routes only, made on the phone (Apple's map with the route's one
/// line and a small dot at each end; small enough for History's rows at w=320). Anything else is a 404. No CORS headers: the page can
/// show it in an <img>, but its scripts can't read its pixels.
public enum RoutePicture {
    public static let host = "route"
    public enum Theme: String, Sendable { case dark, light }
    /// Widths in pixels (the summary's map on the largest iPhone is 1290).
    public static let widths: ClosedRange<Int> = 320...1290
    public static let heights: ClosedRange<Int> = 160...1290
    /// With no `w`: the summary's map on a 390-point screen at 2x.
    public static let defaultWidth = 780

    public struct Request: Equatable, Sendable {
        public var id: String
        public var theme: Theme
        public var width: Int
        public var height: Int
    }

    /// True for any address on the route host (the scheme handler answers it, with a picture or a 404).
    public static func isRoute(_ url: URL?) -> Bool {
        url?.scheme?.lowercased() == Navigation.bundleScheme && url?.host?.lowercased() == host
    }

    /// The request, or nil (a 404): exactly `/<id>.png` on the route host, a route id, a known theme (dark when left
    /// out), whole numbers in range for `w` (780 when left out) and `h` (two thirds of `w` when left out), and no
    /// name, password, port or fragment.
    public static func request(_ url: URL?) -> Request? {
        guard let url, isRoute(url), url.user == nil, url.password == nil, url.port == nil, url.fragment == nil,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let path = parts.path
        guard path.hasPrefix("/"), path.hasSuffix(".png") else { return nil }
        let name = String(path.dropFirst().dropLast(4))
        guard !name.contains("/"), let id = Limits.routeID(name) else { return nil }
        var theme = Theme.dark
        var width: Int?
        var height: Int?
        for item in parts.queryItems ?? [] {
            switch item.name {
            case "theme":
                guard let t = item.value.flatMap(Theme.init(rawValue:)) else { return nil }
                theme = t
            case "w":
                guard let w = whole(item.value), widths.contains(w) else { return nil }
                width = w
            case "h":
                guard let h = whole(item.value), heights.contains(h) else { return nil }
                height = h
            default:
                continue
            }
        }
        let w = width ?? defaultWidth
        let h = height ?? max(heights.lowerBound, Int((Double(w) * 2 / 3).rounded()))
        guard h <= 2 * w else { return nil }
        return Request(id: id, theme: theme, width: w, height: h)
    }

    /// Plain digits only, at most 5 of them.
    static func whole(_ s: String?) -> Int? {
        guard let s, (1...5).contains(s.utf8.count), s.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return Int(s)
    }
}
