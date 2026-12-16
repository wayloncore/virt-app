import Foundation

// Fasting (Tyler, Dec 15, 2026; docs/fasting-2026-12.md). Training's page runs the fast; Virt only does what the web
// can't: the notifications at the right moments, with Virt closed, and a Fasting widget on the Home Screen and the
// Lock Screen. No Live Activity (iOS ends one after 8 hours).
//
// The page posts on the `kinetic` handler, on load and whenever fasting changes:
//   { type: 'fasting', now: { start, end } | null, next: { start, end } | null,
//     later?: [ { start, end } ], alerts: [ { id, at, title, body } ] }
// (moments in epoch milliseconds; `later`, added Dec 16, is the scheduled fasts after `next`, so the widget stays right
// for days on an intermittent schedule without Virt opening). `alerts` is every notification the phone should have pending, and Virt replaces all
// of its pending fasting notifications with that list each time: an empty list clears them. Notifications stay off
// until the person turns them on in the page, which then sends them in `alerts` (and `{ type: 'fastingAlertsAsk' }`
// first, the one moment Virt may ask iOS for permission: `AppRequest.fastingAlertsAsk`).
//
// The words in a notification are the page's, cut to length; Virt adds none of its own.

/// One fast: when it starts and when it's planned to end.
public struct FastingSpan: Codable, Equatable, Sendable {
    public var start: Date
    public var end: Date

    public init(start: Date, end: Date) {
        self.start = start; self.end = end
    }

    /// A fast Virt can use: both moments ones it can do math with, the end after the start, and no longer than
    /// `Limits.longestFast` (a damaged copy kept on the phone fails it and is dropped).
    public var usable: Bool {
        Limits.sane(start) && Limits.sane(end) && end > start && end.timeIntervalSince(start) <= Limits.longestFast
    }

    /// Going at `now`: started, and not yet at its end.
    public func running(at now: Date) -> Bool { start <= now && now < end }
}

/// One notification the page wants pending: its id (stable, so the same id sent again is the same notification), when,
/// and the page's own words.
public struct FastingAlert: Codable, Equatable, Sendable {
    public var id: String
    public var at: Date
    public var title: String
    public var body: String

    public init(id: String, at: Date, title: String, body: String) {
        self.id = id; self.at = at; self.title = title; self.body = body
    }
}

/// The page's last `fasting` message: the running fast (`now`), the next one (`next`), the scheduled ones after it
/// (`later`), and the notifications to have pending (`alerts`). Kept in the shared keychain (SharedStore) for the
/// Fasting widget, and so the notifications can be put in place again once iOS allows them.
///
/// Saved-data rule: fields are only ever added, every new one optional, never renamed or removed. A copy that can't be
/// read whole reads what it can.
public struct FastingInfo: Codable, Equatable, Sendable {
    public var now: FastingSpan?
    public var next: FastingSpan?
    public var alerts: [FastingAlert]
    /// When Virt got it (Virt's own field, not the page's).
    public var receivedAt: Date?
    /// The scheduled fasts after `next`, soonest first (added Dec 16; empty from a page that doesn't send them).
    public var later: [FastingSpan]

    public init(now: FastingSpan? = nil, next: FastingSpan? = nil, alerts: [FastingAlert] = [], receivedAt: Date? = nil,
                later: [FastingSpan] = []) {
        self.now = now; self.next = next; self.alerts = alerts; self.receivedAt = receivedAt; self.later = later
    }

    enum CodingKeys: String, CodingKey { case now, next, alerts, receivedAt, later }

    /// Every fast the widget walks, in the page's order: `now`, `next`, then `later` (only the usable ones).
    public var fasts: [FastingSpan] { ([now, next].compactMap { $0 } + later).filter(\.usable) }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        now = (try? c.decodeIfPresent(FastingSpan.self, forKey: .now)) ?? nil
        next = (try? c.decodeIfPresent(FastingSpan.self, forKey: .next)) ?? nil
        alerts = ((try? c.decodeIfPresent([FastingAlert].self, forKey: .alerts)) ?? nil) ?? []
        receivedAt = (try? c.decodeIfPresent(Date.self, forKey: .receivedAt)) ?? nil
        later = ((try? c.decodeIfPresent([FastingSpan].self, forKey: .later)) ?? nil) ?? []
    }

    /// The same fasts, whatever the notifications and when it arrived: whether the widget needs drawing again.
    public func sameFasts(as other: FastingInfo?) -> Bool {
        guard let other else { return false }
        return now == other.now && next == other.next && later == other.later
    }

    /// As kept from the moment it arrived: the notifications already past, or more than `Limits.fastingAhead` away, are
    /// dropped (a later one never comes back), and `receivedAt` is set.
    public func received(at moment: Date) -> FastingInfo {
        var f = self
        f.alerts = alerts.filter { $0.at > moment && $0.at.timeIntervalSince(moment) <= Limits.fastingAhead }
        f.receivedAt = moment
        return f
    }

    // MARK: - Stored copy (JSON)

    public func encoded() -> Data? { try? JSONEncoder().encode(self) }

    /// A kept copy, with anything Virt can't use dropped (a fast that fails `usable`, an alert with a bad id or time).
    public static func decodeStored(_ data: Data) -> FastingInfo? {
        guard var f = try? JSONDecoder().decode(FastingInfo.self, from: data) else { return nil }
        if f.now?.usable == false { f.now = nil }
        if f.next?.usable == false { f.next = nil }
        f.later = Array(f.later.filter(\.usable).prefix(Limits.laterFasts))
        f.alerts = Array(f.alerts.filter { Limits.fastingID($0.id) != nil && Limits.sane($0.at) }.prefix(Limits.fastingAlerts))
        return f
    }

    // MARK: - The page's message

    /// Reads the page's `fasting` message (`BridgeMessage.decode`). Throws `Limits.Bad`, and the whole message is
    /// ignored, when:
    /// - a number isn't finite or is out of range (`Limits.time`), anywhere in it;
    /// - `now` or `next` isn't null and isn't a fast: a start and an end, the end after the start, no longer than
    ///   `Limits.longestFast`;
    /// - `alerts` isn't a list (an empty list is fine: it clears them).
    /// Otherwise: only the first `Limits.fastingAlerts` alerts are read; an alert with a bad id, no time, an id already
    /// listed, or no words at all is dropped; titles are cut to `Limits.fastingTitle`, bodies to `Limits.fastingBody`.
    /// `later` (optional): missing or not a list reads as none; only the first `Limits.laterFasts` are read; an entry that
    /// isn't a fast (no start or end, the end not after the start, longer than `Limits.longestFast`) is dropped, not the
    /// whole message. A number out of range in it still makes the whole message invalid (the first rule, everywhere).
    static func checked(_ data: Data) throws -> FastingInfo {
        let raw = try JSONDecoder().decode(RawFasting.self, from: data)
        let now = try span(raw.now)
        let next = try span(raw.next)
        var later: [FastingSpan] = []
        if case .value(let entries) = raw.later {
            for entry in entries.prefix(Limits.laterFasts) {
                guard let r = entry.span else { continue }
                guard let start = try Limits.time(ms: r.start), let end = try Limits.time(ms: r.end) else { continue }
                let s = FastingSpan(start: start, end: end)
                if s.end > s.start, s.end.timeIntervalSince(s.start) <= Limits.longestFast { later.append(s) }
            }
        }
        guard case .value(let slots) = raw.alerts else { throw Limits.Bad() }
        var seen = Set<String>()
        var alerts: [FastingAlert] = []
        for slot in slots.prefix(Limits.fastingAlerts) {
            guard let a = slot.alert else { continue }
            // a number out of range anywhere makes the whole message invalid, so it's checked before anything is dropped
            guard let at = try Limits.time(ms: a.at) else { continue }
            guard let id = Limits.fastingID(a.id), seen.insert(id).inserted else { continue }
            let title = Limits.cut(a.title ?? "", to: Limits.fastingTitle)
            let body = Limits.cut(a.body ?? "", to: Limits.fastingBody)
            // nothing to show: Virt never writes words of its own into one
            if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            alerts.append(FastingAlert(id: id, at: at, title: title, body: body))
        }
        return FastingInfo(now: now, next: next, alerts: alerts, later: later)
    }

    private static func span(_ sent: Sent<RawSpan>) throws -> FastingSpan? {
        switch sent {
        case .none:
            return nil
        case .bad:
            throw Limits.Bad()
        case .value(let r):
            guard let start = try Limits.time(ms: r.start), let end = try Limits.time(ms: r.end) else { throw Limits.Bad() }
            let s = FastingSpan(start: start, end: end)
            guard s.end > s.start, s.end.timeIntervalSince(s.start) <= Limits.longestFast else { throw Limits.Bad() }
            return s
        }
    }

    /// A field as the page sent it: left out or null, the right shape, or something else.
    enum Sent<T> { case none, value(T), bad }

    /// The message as it comes, read field by field.
    struct RawFasting: Decodable {
        var now: Sent<RawSpan>
        var next: Sent<RawSpan>
        var alerts: Sent<[RawAlertSlot]>
        var later: Sent<[RawSpanSlot]>

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            now = Self.read(c, .now)
            next = Self.read(c, .next)
            alerts = Self.read(c, .alerts)
            later = Self.read(c, .later)
        }

        static func read<T: Decodable>(_ c: KeyedDecodingContainer<Key>, _ k: Key) -> Sent<T> {
            guard c.contains(k) else { return .none }
            if (try? c.decodeNil(forKey: k)) == true { return .none }
            if let v = try? c.decode(T.self, forKey: k) { return .value(v) }
            return .bad
        }

        enum Key: String, CodingKey { case now, next, alerts, later }
    }

    /// A fast as it comes: a number for each moment, or the fast is invalid.
    struct RawSpan: Decodable {
        var start: Double?
        var end: Double?
    }

    /// One entry of `later`: anything that isn't an object with numbers for its moments reads as nothing (dropped).
    struct RawSpanSlot: Decodable {
        var span: RawSpan?
        init(from decoder: Decoder) throws { span = try? RawSpan(from: decoder) }
    }

    /// One entry of `alerts`: anything that isn't an object reads as nothing (that entry is dropped).
    struct RawAlertSlot: Decodable {
        var alert: RawAlert?
        init(from decoder: Decoder) throws { alert = try? RawAlert(from: decoder) }
    }

    /// An alert's fields, each read on its own: a field of the wrong type reads as missing.
    struct RawAlert: Decodable {
        var id: String?
        var at: Double?
        var title: String?
        var body: String?

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? nil
            at = (try? c.decodeIfPresent(Double.self, forKey: .at)) ?? nil
            title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? nil
            body = (try? c.decodeIfPresent(String.self, forKey: .body)) ?? nil
        }

        enum Key: String, CodingKey { case id, at, title, body }
    }
}

/// Whether iOS lets Virt notify, in Virt's words (the app reads UNAuthorizationStatus into this).
public enum NotificationPermission: String, Sendable {
    /// iOS has never asked (Virt asks only on the page's `fastingAlertsAsk`, or for the reminders).
    case notAsked = "not asked"
    /// Turned off for Virt: nothing is scheduled.
    case denied
    /// On (provisional and ephemeral count too).
    case allowed
    /// A state a later iOS adds: nothing is scheduled (only `allowed` schedules), and the page hears it as before.
    case other

    /// What the page hears (`AppPrefs`): `notifications` is off only when iOS has them off (never asked, and a state a
    /// later iOS adds, read on, as they always have)...
    public var pageSaysOn: Bool { self != .denied }
    /// ...and `notificationsAsked` is false only while iOS has never asked on this phone.
    public var asked: Bool { self != .notAsked }
}

/// What Virt does with the page's `fasting` message: the local notifications to have pending, and what the Fasting
/// widget shows at a given moment. Plain values and plain functions, so the tests run them against a fake clock.
public enum FastingPlan {
    /// Every fasting notification's identifier starts with this; nothing else Virt schedules does (the reminders are
    /// `virt.reminder.`, the old timer alerts `virt.timer.`), so neither side ever touches the other's.
    public static let prefix = "virt.fasting."
    /// Their own category (no buttons) and thread, so they group together and apart from the reminders.
    public static let category = "virt.fasting"
    public static let thread = "virt.fasting"
    /// The Fasting widget's kind (the app asks it to draw again whenever the kept fasts change).
    public static let widgetKind = "virt.fasting"

    public static func identifier(_ id: String) -> String { prefix + id }
    public static func isFasting(_ identifier: String) -> Bool { identifier.hasPrefix(prefix) }

    /// One local notification to have pending: a plain alert at `fireAt`, with iOS's default sound.
    public struct Pending: Equatable, Sendable {
        public var identifier: String
        public var fireAt: Date
        public var title: String
        public var body: String
    }

    /// A notification is never scheduled this close to its moment (iOS needs a wait of more than 0, and a wait clamped up
    /// to a second would show one that just came due a second time).
    public static let tooSoon: TimeInterval = 1
    /// A pending notification this close to its moment is never taken out: it's about to show, and the page's list no
    /// longer has it only because its moment has just passed.
    public static let aboutToShow: TimeInterval = 2
    /// Where each fasting notification keeps the moment Virt set it for (its userInfo), so a replacement can tell one
    /// that's about to show.
    public static let userInfoKey = "virtAt"

    /// The notifications to have pending at `now`: the page's alerts still more than `tooSoon` ahead and no more than
    /// `Limits.fastingAhead` away, at most `Limits.fastingAlerts`, only while iOS lets Virt notify. None with nothing
    /// kept, or when iOS has never asked or has them off.
    public static func pending(_ info: FastingInfo?, now: Date, permission: NotificationPermission) -> [Pending] {
        guard permission == .allowed, let info else { return [] }
        return info.alerts
            .filter { $0.at.timeIntervalSince(now) > tooSoon && $0.at.timeIntervalSince(now) <= Limits.fastingAhead
                && Limits.fastingID($0.id) != nil }
            .prefix(Limits.fastingAlerts)
            .map { Pending(identifier: Self.identifier($0.id), fireAt: $0.at, title: $0.title, body: $0.body) }
    }

    /// One notification iOS has pending, as Virt reads it back: its identifier, and the moment Virt set it for (from
    /// `userInfoKey`; nil for one without it).
    public struct Scheduled: Equatable, Sendable {
        public var identifier: String
        public var fireAt: Date?
        public init(identifier: String, fireAt: Date?) {
            self.identifier = identifier; self.fireAt = fireAt
        }
    }

    /// One replacement of the pending fasting notifications, in this order: take out `remove`, then put in `add`.
    public struct Replacement: Equatable, Sendable {
        public var remove: [String]
        public var add: [Pending]
    }

    /// How the pending fasting notifications become the kept list. First `remove`: every fasting one not on the list,
    /// except one due within `aboutToShow` (it's about to show). Then `add`: each one on the list, in the page's order
    /// (soonest first), each replacing any pending one with its identifier. Nothing is added with no one signed in
    /// (`reapplies`, or a message from the page), or while iOS doesn't let Virt notify; then every fasting one goes. The
    /// reminders and anything else are never touched.
    public static func replacement(_ info: FastingInfo?, pending scheduled: [Scheduled], now: Date, permission: NotificationPermission,
                                   signedIn: Bool) -> Replacement {
        let add = signedIn ? pending(info, now: now, permission: permission) : []
        let kept = Set(add.map(\.identifier))
        let remove = scheduled.filter { s in
            guard isFasting(s.identifier), !kept.contains(s.identifier) else { return false }
            if let at = s.fireAt, at.timeIntervalSince(now) <= aboutToShow { return false }
            return true
        }.map(\.identifier)
        return Replacement(remove: remove, add: add)
    }

    /// The wait to give iOS for a notification at `fireAt`, worked out at the moment it's added: nil (it isn't added) when
    /// it's due within `tooSoon`.
    public static func wait(until fireAt: Date, now: Date) -> TimeInterval? {
        let w = fireAt.timeIntervalSince(now)
        return w > tooSoon ? w : nil
    }

    /// Whether the kept list may be put in place again (Virt came forward, or the page asked iOS): only while someone is
    /// signed in on a door that can have fasting (never signed out, never a guest), and only a list the page sent since
    /// this launch. A copy kept by an earlier launch may be someone else's (121, then 120, whose sign-out leaves fasting
    /// behind, then 121 again with another person signed in) and is never brought back; the page sends its own list as it
    /// loads.
    public static func reapplies(door: Door?, guest: Bool, sentThisLaunch: Bool) -> Bool {
        door != nil && !guest && sentThisLaunch
    }

    /// Every fasting notification among these identifiers, pending or delivered: what a sign-out, a delete or a guest
    /// takes away.
    public static func all(_ identifiers: [String]) -> [String] { identifiers.filter(isFasting) }

    /// The test build's status line: "fasting 2 alerts · widget fasting · notify allowed".
    public static func statusLine(scheduled: Int, display: FastingDisplay, permission: NotificationPermission) -> String {
        "fasting \(scheduled) alerts · widget \(display.state.rawValue) · notify \(permission.rawValue)"
    }

    // MARK: - The widget's timeline

    /// How long the widget waits to ask again when the kept copy can't be read at all (before the phone's first unlock,
    /// the keychain says no): never "nothing, for good".
    public static let unreadableRetry: TimeInterval = 15 * 60

    /// The moments the widget has to be drawn again without the app: now, each start and end still ahead in `now`, `next`
    /// and `later` (a fast begins or ends, and the next one takes over), and each midnight before the last of them (the
    /// day's name in "ends Tue 8:30 AM" changes), never more than `Limits.fastingAhead` ahead. `reloadAt`, when it asks
    /// for a fresh timeline: the next local midnight at the latest, always (as the Today widget does), or
    /// `unreadableRetry` from now when the copy couldn't be read (`readable` false: then only now, as nothing known).
    public static func timeline(_ info: FastingInfo?, from now: Date, calendar: Calendar = .current,
                                readable: Bool = true) -> (dates: [Date], reloadAt: Date) {
        guard readable else { return ([now], now.addingTimeInterval(unreadableRetry)) }
        let today = calendar.startOfDay(for: now)
        let midnight = calendar.date(byAdding: .day, value: 1, to: today) ?? now.addingTimeInterval(24 * 60 * 60)
        let fasts = info?.fasts ?? []
        let changes = fasts.flatMap { [$0.start, $0.end] }.filter { $0 > now }
        guard let last = changes.max() else { return ([now], midnight) }
        let until = min(last, now.addingTimeInterval(Limits.fastingAhead))
        var dates = Set(changes.filter { $0 <= until })
        dates.insert(now)
        var n = 1
        while let m = calendar.date(byAdding: .day, value: n, to: today), m <= until, n <= 9 {
            if m > now { dates.insert(m) }
            n += 1
        }
        return (dates.sorted(), midnight)
    }

    /// Every moment the widget is drawn again by itself: the timeline's (`timeline`: now, every start and end, midnight),
    /// and each moment the small circle's words change during a fast (`circleMoments`: hourly, and each minute in the last
    /// hour) until `circleBeyondReload` past the timeline's `reloadAt` (or the fast's end, if sooner). The other families'
    /// time left is the system's own text, which counts by itself. At most `maxEntries`: the timeline's own moments are
    /// always kept (42 at most: now, 16 fasts' starts and ends, 9 midnights), then the circle's, soonest first.
    public static let maxEntries = 240

    /// How long past `reloadAt` (the next midnight) the circle's entries go on, so a refresh iOS runs late never leaves it
    /// on the night's word through the morning (an 8 PM to noon fast would otherwise say "11 hr" until the refresh came).
    /// `reloadAt` itself is unchanged.
    public static let circleBeyondReload: TimeInterval = 12 * 60 * 60

    public static func entries(_ info: FastingInfo?, from now: Date, calendar: Calendar = .current,
                               readable: Bool = true) -> (dates: [Date], reloadAt: Date) {
        let base = timeline(info, from: now, calendar: calendar, readable: readable)
        guard readable else { return base }
        let kept = Set(base.dates)
        let limit = base.reloadAt.addingTimeInterval(circleBeyondReload)
        var circle = Set<Date>()
        for f in info?.fasts ?? [] { circle.formUnion(circleMoments(f, after: now, through: limit)) }
        let room = max(0, maxEntries - kept.count)
        return (kept.union(circle.subtracting(kept).sorted().prefix(room)).sorted(), base.reloadAt)
    }

    /// What the widget shows at `now`: the kept copy's fasts, or, when it couldn't be read at all, a neutral state that
    /// claims nothing (`FastingDisplay.unreadable`).
    public static func shown(_ info: FastingInfo?, at now: Date, readable: Bool, calendar: Calendar = .current) -> FastingDisplay {
        readable ? info.display(at: now, calendar: calendar) : .unreadable
    }

    // MARK: - The small circle's time left

    /// The time left as the Lock Screen's small circle says it (no self-counting text fits there with its units), in
    /// words that change at most once an hour, and once a minute in the last hour: "1 day" over "17 hr" (a day or more),
    /// "6 hr", "29 min", "<1 min". Never a bare clock.
    public static func circleLeft(_ left: TimeInterval) -> [String] {
        let r = left.isFinite ? max(0, left) : 0
        if r >= 86_400 {
            let d = Int(r / 86_400)
            let h = Int((r - Double(d) * 86_400) / 3600)
            let day = d == 1 ? "1 day" : "\(d) days"
            return h > 0 ? [day, "\(h) hr"] : [day]
        }
        if r >= 3600 { return ["\(Int(r / 3600)) hr"] }
        if r >= 60 { return ["\(Int(r / 60)) min"] }
        return ["<1 min"]
    }

    /// When `circleLeft` changes during the fast `f`, after `now` and no later than `limit`: each whole hour left, and
    /// each whole minute in the last hour.
    public static func circleMoments(_ f: FastingSpan, after now: Date, through limit: Date) -> [Date] {
        guard f.usable else { return [] }
        let hours = Int(f.end.timeIntervalSince(f.start) / 3600)
        let marks = (1...max(1, hours)).map { Double($0) * 3600 } + (1...59).map { Double($0) * 60 }
        return marks.map { f.end.addingTimeInterval(-$0) }.filter { $0 > now && $0 <= limit && $0 >= f.start }
    }

    // MARK: - Words

    static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// The time of day, as the widget says it: "8:30 AM".
    public static func clock(_ d: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: d)
        return TodayInfo.clockLabel(String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)) ?? ""
    }

    /// The day, as the widget says it: "" today, "Tue" in the next six days, "Dec 22" after that.
    public static func day(_ d: Date, now: Date, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: d)).day ?? 0
        if days == 0 { return "" }
        let c = calendar.dateComponents([.weekday, .month, .day], from: d)
        if (1...6).contains(days) { return TodayInfo.shortDays[min(6, max(0, (c.weekday ?? 1) - 1))] }
        return months[min(11, max(0, (c.month ?? 1) - 1))] + " \(c.day ?? 1)"
    }

    /// When, as the widget says it: "8:30 AM" today, "Tue 8:30 AM" in the next six days, "Dec 22, 8:30 AM" after that.
    public static func when(_ d: Date, now: Date, calendar: Calendar = .current) -> String {
        let time = Self.clock(d, calendar: calendar)
        let dayWords = Self.day(d, now: now, calendar: calendar)
        if dayWords.isEmpty { return time }
        // a weekday has no number in it; a date does, and a comma keeps it apart from the time
        return dayWords.rangeOfCharacter(from: .decimalDigits) == nil ? "\(dayWords) \(time)" : "\(dayWords), \(time)"
    }
}

/// What the Fasting widget shows at one moment, worked out from the last `fasting` message and the clock:
/// - fasting: a fast is going (`now`, or `next` once its start has come: a scheduled fast starts by itself): "Fasting",
///   the time left (the widget's own timer text counts it down), and "ends 8:30 AM";
/// - next: none going, one ahead: "Next fast" and when it starts;
/// - none: "No fast running".
/// A `now` whose end has passed isn't going, so a copy kept from yesterday never claims a fast is running.
public struct FastingDisplay: Equatable, Sendable {
    public enum State: String, Sendable {
        case fasting, next, none
        /// The kept copy couldn't be read (before the phone's first unlock): nothing is claimed.
        case unknown
    }

    public var state: State
    /// The fast shown (the one going, or the next one); nil for none.
    public var start: Date?
    public var end: Date?
    /// "8:30 AM", "Tue 8:30 AM" (`FastingPlan.when`); "" for none.
    public var startWhen: String
    public var endWhen: String
    /// The start's day and time apart: "" today, "Tue"; "8:00 PM".
    public var startDay: String
    public var startTime: String
    /// While fasting, the small circle's time left at this moment (`FastingPlan.circleLeft`): "6 hr", or "1 day" over
    /// "17 hr"; empty otherwise.
    public var circle: [String]

    public init(state: State, start: Date? = nil, end: Date? = nil, startWhen: String = "", endWhen: String = "",
                startDay: String = "", startTime: String = "", circle: [String] = []) {
        self.state = state; self.start = start; self.end = end; self.startWhen = startWhen; self.endWhen = endWhen
        self.startDay = startDay; self.startTime = startTime; self.circle = circle
    }

    /// The fast `f` as shown at `now`.
    init(state: State, fast f: FastingSpan, now: Date, calendar: Calendar) {
        self.init(state: state, start: f.start, end: f.end, startWhen: FastingPlan.when(f.start, now: now, calendar: calendar),
                  endWhen: FastingPlan.when(f.end, now: now, calendar: calendar),
                  startDay: FastingPlan.day(f.start, now: now, calendar: calendar), startTime: FastingPlan.clock(f.start, calendar: calendar),
                  // the words from this moment on: at an entry placed exactly on a whole hour or minute left, the new
                  // value (a half second on, so the boundary and any rounding in the moment's arithmetic never show
                  // the old one for a whole step)
                  circle: state == .fasting ? FastingPlan.circleLeft(f.end.timeIntervalSince(now) - 0.5) : [])
    }

    /// Nothing kept, or nothing going and nothing ahead.
    public static let empty = FastingDisplay(state: .none)

    /// The kept copy couldn't be read at all (before the phone's first unlock): the caption and the hourglass only.
    public static let unreadable = FastingDisplay(state: .unknown)

    /// "Fasting", "Next fast", "No fast running"; nothing when it can't be read.
    public var title: String {
        switch state {
        case .fasting: return "Fasting"
        case .next: return "Next fast"
        case .none: return "No fast running"
        case .unknown: return ""
        }
    }

    /// The small line over it on the Lock Screen and the Home Screen.
    public var caption: String { state == .next ? "NEXT FAST" : "FASTING" }

    /// "ends 8:30 AM".
    public var endLine: String { endWhen.isEmpty ? "" : "ends \(endWhen)" }

    /// "starts 8:00 PM".
    public var startLine: String { startWhen.isEmpty ? "" : "starts \(startWhen)" }

    /// The fast as a range for the system's timer text and bar, the start never after the end.
    public var range: ClosedRange<Date>? {
        guard let start, let end else { return nil }
        return min(start, end)...end
    }

    /// For the widget picker: nine hours into a 16-hour fast.
    public static func sample(now: Date, calendar: Calendar = .current) -> FastingDisplay {
        let start = now.addingTimeInterval(-9 * 3600)
        return FastingDisplay(state: .fasting, fast: FastingSpan(start: start, end: start.addingTimeInterval(16 * 3600)), now: now,
                              calendar: calendar)
    }
}

extension Optional where Wrapped == FastingInfo {
    /// What the Fasting widget shows at `now` (nothing kept: none).
    public func display(at now: Date, calendar: Calendar = .current) -> FastingDisplay {
        let fasts = self?.fasts ?? []
        let state: FastingDisplay.State
        let f: FastingSpan
        if let going = fasts.first(where: { $0.running(at: now) }) {
            state = .fasting
            f = going
        } else if let ahead = fasts.filter({ $0.start > now }).min(by: { $0.start < $1.start }) {
            state = .next
            f = ahead
        } else {
            return FastingDisplay.empty
        }
        return FastingDisplay(state: state, fast: f, now: now, calendar: calendar)
    }
}

extension FastingInfo {
    /// What the Fasting widget shows at `now`.
    public func display(at now: Date, calendar: Calendar = .current) -> FastingDisplay {
        Optional(self).display(at: now, calendar: calendar)
    }
}
