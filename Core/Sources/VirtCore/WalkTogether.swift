import Foundation

// Walking together, live (Tyler, Jan 1, 2027: "Just time and distance"; the contract is docs/walk-bridge.md, "Walking
// together"; the website's switch is `training-walk-together`, off until he approves it). Nothing here does anything until
// the page says who a walk is with (`walk.together`), which it never does with the switch off.
//
// The rule: while both people said yes, each phone sends its own walk's time, distance and whether it's walking, paused
// or finished to Virt's server, and reads the friend's. Never a place, a route, steps or a pace. The walk itself never
// waits for any of it and never changes because of it. These are the rules, plain values tested on Linux; the app's side is
// App/WalkTogether.swift (the sending) and Engine's "Walking together".

/// What the page says: this walk is with someone (or, with an empty `room`, with nobody after all).
public struct TogetherMessage: Equatable, Sendable {
    public static let type = "walk.together"
    /// The walk it's for.
    public var id: String
    /// What the two phones share, made by the website ("" ends it).
    public var room: String
    /// The friend's first name, as Friends shows it.
    public var name: String
    /// They've said yes already (this phone joined theirs).
    public var joined: Bool
    /// The server has the invite (or this phone's yes). Until then the line shows and nothing is asked: the server wouldn't
    /// know the room yet.
    public var ready: Bool

    public init(id: String, room: String, name: String, joined: Bool, ready: Bool = true) {
        self.id = id; self.room = room; self.name = name; self.joined = joined; self.ready = ready
    }

    /// True for one of these, valid or not (checked before `WalkMessage`, whose types also start with "walk.").
    public static func isMessage(object: Any) -> Bool { (object as? [String: Any])?["type"] as? String == type }

    public static func decode(object: Any) -> TogetherMessage? {
        guard let d = object as? [String: Any], d["type"] as? String == type,
              let id = Limits.checkedID(d["id"] as? String), let raw = d["room"] as? String else { return nil }
        if raw.isEmpty { return TogetherMessage(id: id, room: "", name: "", joined: false) }
        let name = Limits.cut(((d["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines), to: WalkTogether.nameLimit)
        guard let room = RouteShare.item(raw), !name.isEmpty else { return nil }
        return TogetherMessage(id: id, room: room, name: name, joined: d["joined"] as? Bool ?? false,
                               ready: d["ready"] as? Bool ?? false)
    }
}

/// The friend, as the page hears it on `kinetic:walk` (added, optional). Numbers only.
public struct WalkFriend: Codable, Equatable, Sendable {
    /// "invited", "walking", "paused", "finished", or "over" (it ended for both: the line goes).
    public var state: String
    public var seconds: Int?
    public var meters: Int?
}

/// This phone's walk with a friend. Kept in the walk's own file (added, optional) and gone with it.
public struct WalkTogether: Codable, Equatable, Sendable {
    public enum Phase: String, Codable, Sendable { case invited, on, declined, over }
    public enum FriendState: String, Codable, Sendable { case walking, paused, finished }

    public static let nameLimit = 20
    /// How often it's sent and read: with Virt in front, and with the phone locked or Virt away.
    public static let frontEvery: TimeInterval = 15
    public static let awayEvery: TimeInterval = 60
    /// A friend who's walking and hasn't been heard from for this long: "3 min ago", dimmed. Two locked phones are at
    /// most about two minutes apart when all is well.
    public static let quietAfter: TimeInterval = 150
    /// "Can't this time" stays this long, then the line goes.
    public static let declinedFor: TimeInterval = 10

    public private(set) var walk: String
    public private(set) var room: String
    public private(set) var name: String
    public private(set) var phase: Phase
    public private(set) var friend: FriendState
    public private(set) var seconds: Int?
    public private(set) var meters: Int?
    /// When the friend's walk started (epoch ms, the server's clock).
    public private(set) var startedAt: Double?
    /// When the friend's phone last said anything, on this phone's clock.
    public private(set) var saidAt: Date?
    public private(set) var declinedAt: Date?
    /// The last time it was asked, with this walk running, paused or stopped; and whether the server has this walk's end.
    public private(set) var askedAt: Date?
    public private(set) var said: WalkState?
    public private(set) var told: Bool
    public private(set) var ready: Bool

    public init?(_ m: TogetherMessage) {
        guard !m.room.isEmpty else { return nil }
        walk = m.id; room = m.room; name = m.name
        phase = m.joined ? .on : .invited
        friend = .walking
        told = false
        ready = m.ready
    }

    /// The page says it again (a reload, or the friend's yes): what's known stays.
    public mutating func again(_ m: TogetherMessage) {
        if m.joined, phase == .invited { phase = .on }
        if m.ready { ready = true }
    }

    /// Whether anything is still sent or read: not once the friend finished (this walk's own end is still told), they
    /// said no, or it's over.
    public func going(ended: Bool) -> Bool {
        guard ready else { return false }
        switch phase {
        case .declined, .over: return false
        case .invited, .on: return ended ? !told : !(phase == .on && friend == .finished)
        }
    }

    /// Time to ask? A pause, a resume and the finish go at once; the rest by the clock. Never two at once: the app's
    /// courier sees to that.
    public func due(now: Date, front: Bool, state: WalkState) -> Bool {
        guard going(ended: state == .stopped) else { return false }
        guard let at = askedAt, let said, said == state else { return true }
        let since = now.timeIntervalSince(at)
        return since < 0 || since >= (front ? Self.frontEvery : Self.awayEvery)
    }

    /// Marks an ask, and gives what it sends: the room, and this walk's time, distance and state only once the friend said
    /// yes. Before that, nothing of this walk but its end (which ends the invite).
    public mutating func ask(_ w: WalkBoard, now: Date) -> Data? {
        askedAt = now
        said = w.state
        var d: [String: Any] = ["id": room]
        let ended = w.state == .stopped
        if phase == .on || ended { d["state"] = ended ? "finished" : w.state == .paused ? "paused" : "walking" }
        if phase == .on {
            d["seconds"] = Int(min(43_200, max(0, w.moving(at: now))).rounded())
            d["meters"] = Int(min(WalkBoard.maxMeters, max(0, w.meters)).rounded())
        }
        return try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys])
    }

    /// The server's answer. No answer (no signal, a busy server) changes nothing: the line ages, and it's asked again.
    /// `ended`: this walk was over when it was asked.
    public mutating func take(status: Int, body: Data, now: Date, ended: Bool) {
        if status == 404 || status == 403 {
            // Friends isn't open to this person now, or the switch is off: it's over, without a word
            phase = .over
            return
        }
        guard (200...299).contains(status), let j = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let state = j["state"] as? String else { return }
        if ended { told = true }
        switch state {
        case "waiting": return
        case "declined":
            if phase != .declined { phase = .declined; declinedAt = now }
            return
        case "on", "over": break
        default: return
        }
        guard let f = j["friend"] as? [String: Any] else {
            // over for both with nothing said of them: stopped, no longer friends, or both already told. Never why. What was
            // heard of a friend who finished stays for the summary
            if state == "over", !(ended && phase == .on && friend == .finished) { phase = .over }
            return
        }
        phase = .on
        friend = (f["state"] as? String).flatMap(FriendState.init(rawValue:)) ?? .walking
        if let s = Self.whole(f["seconds"], 43_200), let m = Self.whole(f["meters"], Int(WalkBoard.maxMeters)) {
            seconds = s
            meters = m
            saidAt = now.addingTimeInterval(-Double(Self.whole(f["ago"], 86_400) ?? 0))
        }
        if let at = WalkStartOptions.number(f["startedAt"]), at.isFinite, at > 0, at < 1e14 { startedAt = at }
    }

    private static func whole(_ v: Any?, _ most: Int) -> Int? {
        guard let n = WalkStartOptions.number(v), n.isFinite, n >= 0, n <= Double(most) else { return nil }
        return Int(n.rounded())
    }

    // MARK: - What's shown

    /// The friend's line on the live walk.
    public struct Line: Equatable, Sendable {
        /// "Inviting", "Joining", "Invited", "Walking", "Paused", "3 min ago", "Finished", "Can't this time", or "" beside a distance.
        public var word: String
        public var seconds: Int?
        public var meters: Int?
        /// The name and the numbers are quiet: no answer yet, or not heard from in a while.
        public var dim: Bool
    }

    /// nil: no line (they said no a moment ago, or it's over).
    public func line(now: Date) -> Line? {
        switch phase {
        case .over: return nil
        // on its way (or waiting for a signal): said as it is
        case _ where !ready: return Line(word: phase == .on ? "Joining" : "Inviting", seconds: nil, meters: nil, dim: true)
        case .invited: return Line(word: "Invited", seconds: nil, meters: nil, dim: true)
        case .declined:
            guard let at = declinedAt, now.timeIntervalSince(at) < Self.declinedFor else { return nil }
            return Line(word: "Can't this time", seconds: nil, meters: nil, dim: true)
        case .on: break
        }
        switch friend {
        case .finished: return Line(word: "Finished", seconds: seconds, meters: meters, dim: false)
        case .paused: return Line(word: "Paused", seconds: seconds, meters: meters, dim: false)
        case .walking:
            // a friend whose Virt is older says nothing: they're walking, and that's all that's known
            guard meters != nil, let at = saidAt else { return Line(word: "Walking", seconds: nil, meters: nil, dim: false) }
            let quiet = now.timeIntervalSince(at)
            guard quiet >= Self.quietAfter else { return Line(word: "", seconds: seconds, meters: meters, dim: false) }
            let m = Int(quiet / 60)
            return Line(word: m < 60 ? "\(m) min ago" : "Over an hour ago", seconds: seconds, meters: meters, dim: true)
        }
    }

    /// The friend's average for a mile or a kilometer, by the same rule as this phone's own; nil under 200 m.
    public func averagePace(_ unit: WalkUnit) -> Int? {
        guard let s = seconds, let m = meters, s > 0, Double(m) >= WalkBoard.paceWindow else { return nil }
        let p = Double(s) / (Double(m) / unit.meters)
        let k = unit.meters / 1_000
        guard p.isFinite, p >= Double(WalkBoard.paceRange.lowerBound) * k, p <= Double(WalkBoard.paceRange.upperBound) * k else { return nil }
        return Int(p.rounded())
    }

    /// What the page hears.
    public var heard: WalkFriend {
        switch phase {
        case .invited: return WalkFriend(state: "invited", seconds: nil, meters: nil)
        case .declined, .over: return WalkFriend(state: "over", seconds: nil, meters: nil)
        case .on: return WalkFriend(state: friend.rawValue, seconds: seconds, meters: meters)
        }
    }

    /// Stop sharing (or the page's empty `room`): at once here, whatever the server hears.
    public mutating func stop() { phase = .over }

    /// What's read back from the walk's file: only this walk's, with a room and a name that can be one.
    public static func restored(_ t: WalkTogether?, walk: String) -> WalkTogether? {
        guard let t, t.walk == walk, RouteShare.item(t.room) != nil, !t.name.isEmpty, t.name.count <= nameLimit,
              Limits.sane(t.saidAt), Limits.sane(t.askedAt), Limits.sane(t.declinedAt) else { return nil }
        return t
    }

    // MARK: - Where

    public static let liveURL = URL(string: PageStart.apiBase + "/live/train/walk-together/live")!
    public static let stopURL = URL(string: PageStart.apiBase + "/live/train/walk-together/stop")!
    public var stopBody: Data? { try? JSONSerialization.data(withJSONObject: ["id": room]) }

    /// The page is told `kineticApp.walkTogether`: the friends' door, never a guest.
    public static func tellsPage(door: Door?, guest: Bool) -> Bool { door == .friend && !guest }
}
