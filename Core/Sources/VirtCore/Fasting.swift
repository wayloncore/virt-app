import Foundation

// Fasting (Tyler, Dec 15, 2026; docs/fasting-2026-12.md). Training's page runs the fast; Virt only does what the web
// can't: the notifications at the right moments, with Virt closed, and a Fasting widget on the Home Screen and the
// Lock Screen. No Live Activity (iOS ends one after 8 hours).
//
// The page posts on the `kinetic` handler, on load and whenever fasting changes:
//   { type: 'fasting', now: { start, end } | null, next: { start, end } | null,
//     alerts: [ { id, at, title, body } ] }
// (moments in epoch milliseconds). `alerts` is every notification the phone should have pending, and Virt replaces all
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

/// The page's last `fasting` message: the running fast (`now`), the next one (`next`), and the notifications to have
/// pending (`alerts`). Kept in the shared keychain (SharedStore) for the Fasting widget, and so the notifications can be
/// put in place again once iOS allows them.
///
/// Saved-data rule: fields are only ever added, every new one optional, never renamed or removed. A copy that can't be
/// read whole reads what it can.
public struct FastingInfo: Codable, Equatable, Sendable {
    public var now: FastingSpan?
    public var next: FastingSpan?
    public var alerts: [FastingAlert]
    /// When Virt got it (Virt's own field, not the page's).
    public var receivedAt: Date?

    public init(now: FastingSpan? = nil, next: FastingSpan? = nil, alerts: [FastingAlert] = [], receivedAt: Date? = nil) {
        self.now = now; self.next = next; self.alerts = alerts; self.receivedAt = receivedAt
    }

    enum CodingKeys: String, CodingKey { case now, next, alerts, receivedAt }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        now = (try? c.decodeIfPresent(FastingSpan.self, forKey: .now)) ?? nil
        next = (try? c.decodeIfPresent(FastingSpan.self, forKey: .next)) ?? nil
        alerts = ((try? c.decodeIfPresent([FastingAlert].self, forKey: .alerts)) ?? nil) ?? []
        receivedAt = (try? c.decodeIfPresent(Date.self, forKey: .receivedAt)) ?? nil
    }

    /// The same fasts, whatever the notifications and when it arrived: whether the widget needs drawing again.
    public func sameFasts(as other: FastingInfo?) -> Bool {
        guard let other else { return false }
        return now == other.now && next == other.next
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
    static func checked(_ data: Data) throws -> FastingInfo {
        let raw = try JSONDecoder().decode(RawFasting.self, from: data)
        let now = try span(raw.now)
        let next = try span(raw.next)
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
        return FastingInfo(now: now, next: next, alerts: alerts)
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

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            now = Self.read(c, .now)
            next = Self.read(c, .next)
            alerts = Self.read(c, .alerts)
        }

        static func read<T: Decodable>(_ c: KeyedDecodingContainer<Key>, _ k: Key) -> Sent<T> {
            guard c.contains(k) else { return .none }
            if (try? c.decodeNil(forKey: k)) == true { return .none }
            if let v = try? c.decode(T.self, forKey: k) { return .value(v) }
            return .bad
        }

        enum Key: String, CodingKey { case now, next, alerts }
    }

    /// A fast as it comes: a number for each moment, or the fast is invalid.
    struct RawSpan: Decodable {
        var start: Double?
        var end: Double?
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

    /// The notifications to have pending at `now`: the page's alerts still ahead (no more than `Limits.fastingAhead`
    /// away), at most `Limits.fastingAlerts`, only while iOS lets Virt notify. None with nothing kept, or when iOS has
    /// never asked or has them off.
    public static func pending(_ info: FastingInfo?, now: Date, permission: NotificationPermission) -> [Pending] {
        guard permission == .allowed, let info else { return [] }
        return info.alerts
            .filter { $0.at > now && $0.at.timeIntervalSince(now) <= Limits.fastingAhead && Limits.fastingID($0.id) != nil }
            .prefix(Limits.fastingAlerts)
            .map { Pending(identifier: Self.identifier($0.id), fireAt: $0.at, title: $0.title, body: $0.body) }
    }

    /// Which pending notifications to remove (their identifiers, as iOS lists them): every fasting one that isn't to be
    /// kept. The ones kept are added again, which replaces each in place (same identifier). Anything that isn't
    /// fasting's (the reminders) is never touched.
    public static func toRemove(pending: [String], keep: [Pending]) -> [String] {
        let kept = Set(keep.map(\.identifier))
        return pending.filter { isFasting($0) && !kept.contains($0) }
    }

    /// Every fasting notification among these identifiers, pending or delivered: what a sign-out, a delete or a guest
    /// takes away.
    public static func all(_ identifiers: [String]) -> [String] { identifiers.filter(isFasting) }

    /// The test build's status line: "fasting 2 alerts · widget fasting · notify allowed".
    public static func statusLine(scheduled: Int, display: FastingDisplay, permission: NotificationPermission) -> String {
        "fasting \(scheduled) alerts · widget \(display.state.rawValue) · notify \(permission.rawValue)"
    }

    // MARK: - The widget's timeline

    /// The moments the widget has to be drawn again without the app: now, each start and end still ahead (a fast
    /// begins or ends, and the next one takes over), and each midnight before the last of them (the day's name in
    /// "ends Tue 8:30 AM" changes). Never more than `Limits.fastingAhead` ahead; `reloadAt` is when to ask again if
    /// there's more after that, nil when nothing changes after the last moment (then nothing's running or next, until
    /// the page sends another message and the app asks the widget to draw again).
    public static func timeline(_ info: FastingInfo?, from now: Date, calendar: Calendar = .current) -> (dates: [Date], reloadAt: Date?) {
        let fasts = [info?.now, info?.next].compactMap { $0 }.filter(\.usable)
        let changes = fasts.flatMap { [$0.start, $0.end] }.filter { $0 > now }
        guard let last = changes.max() else { return ([now], nil) }
        let horizon = now.addingTimeInterval(Limits.fastingAhead)
        let until = min(last, horizon)
        var dates = Set(changes.filter { $0 <= until })
        dates.insert(now)
        let today = calendar.startOfDay(for: now)
        var n = 1
        while let midnight = calendar.date(byAdding: .day, value: n, to: today), midnight <= until, n <= 9 {
            if midnight > now { dates.insert(midnight) }
            n += 1
        }
        return (dates.sorted(), last > horizon ? horizon : nil)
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
    public enum State: String, Sendable { case fasting, next, none }

    public var state: State
    /// The fast shown (the one going, or the next one); nil for none.
    public var start: Date?
    public var end: Date?
    /// "8:30 AM", "Tue 8:30 AM" (`FastingPlan.when`); "" for none.
    public var startWhen: String
    public var endWhen: String
    /// The start's day and time apart, for the Lock Screen's small circle: "" today, "Tue"; "8:00 PM".
    public var startDay: String
    public var startTime: String

    public init(state: State, start: Date? = nil, end: Date? = nil, startWhen: String = "", endWhen: String = "",
                startDay: String = "", startTime: String = "") {
        self.state = state; self.start = start; self.end = end; self.startWhen = startWhen; self.endWhen = endWhen
        self.startDay = startDay; self.startTime = startTime
    }

    /// The fast `f` as shown at `now`.
    init(state: State, fast f: FastingSpan, now: Date, calendar: Calendar) {
        self.init(state: state, start: f.start, end: f.end, startWhen: FastingPlan.when(f.start, now: now, calendar: calendar),
                  endWhen: FastingPlan.when(f.end, now: now, calendar: calendar),
                  startDay: FastingPlan.day(f.start, now: now, calendar: calendar), startTime: FastingPlan.clock(f.start, calendar: calendar))
    }

    /// Nothing kept, or nothing going and nothing ahead.
    public static let empty = FastingDisplay(state: .none)

    /// "Fasting", "Next fast", "No fast running".
    public var title: String {
        switch state {
        case .fasting: return "Fasting"
        case .next: return "Next fast"
        case .none: return "No fast running"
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
        let fasts = [self?.now, self?.next].compactMap { $0 }.filter(\.usable)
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
